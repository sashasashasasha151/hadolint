# Invariants that types could enforce

Each entry has two parts.

The first part (invariant, where, upheld today, breaks it) was written in step
1, before any code was changed. Its line numbers and its "breaks it" snippet
refer to the code as it was then; every such snippet compiled.

The second part, **Encoded** or **Not encoded**, was added in step 2. Its line
numbers refer to the code as it is now. Every "error:" shown there is what GHC
9.10.3 reports for that snippet against the new code.

| | |
|---|---|
| Encoded | I1, I3, I4, I5, I7, I8, I9, I10, I11, I12, I13, I14, I15, I26 |
| Not encoded | I2, I6, I16, I17, I18, I19, I20, I21, I22, I23, I24, I25, I27, I28 |

Of the fourteen not encoded, three (I17, I19, I22) cannot be encoded without
changing what hadolint reports, because the code as found does not uphold
them: see "Suspected bugs".

---

## Results and reporting

### I1. A `Result` is either one parse error or a list of checks, never both

`Result` has two independent fields, `errors` and `checks`. The code relies on
exactly one of two shapes: one parse error and no checks, or no errors and
some checks. The exit code logic depends on it.

- Where: `src/Hadolint/Formatter/Format.hs:91-101` (type, `toResult`),
  `app/Main.hs:25-29` (`noFailure` matches three shapes),
  `app/embedded.hs:49-56` (builds `Result` by hand), every formatter
  (`Formatter/*.hs`, e.g. `Checkstyle.hs:60-65`, `JUnit.hs:79-97`).
- Upheld today: by convention. `toResult` and `embedded.hs` happen to build
  only the two legal shapes.
- Breaks it:

  ```haskell
  bad :: ParseErrorBundle s e -> Failures -> Result s e
  bad err fails = Result "Dockerfile" (Seq.fromList [err, err]) fails
  -- formatters print the checks of a file that did not parse;
  -- Main.noFailure silently ignores `fails` when deciding the exit code
  ```

- **Encoded.** `Result` now has two fields: `fileName` and
  `outcome :: Either (ParseErrorBundle s e) Failures`
  (`src/Hadolint/Formatter/Format.hs:107-124`). `errors` and `checks` are now
  functions derived from `outcome`, so the nine formatters read the same two
  views as before but cannot be handed a value with both. `Main.noFailure` is
  two clauses over `Left`/`Right` (`app/Main.hs:25-28`), and `embedded.hs`
  builds `Left err` or `Right checks`. Test code: the four places that built
  a `Result` by hand (`test/Helpers.hs`, `test/Hadolint/Formatter/SonarQubeSpec.hs`)
  now write `Result name (Right checks)`.

  ```haskell
  bad err fails = Result "Dockerfile" (Seq.fromList [err, err]) fails
  -- error: The function ‘Result’ is applied to three visible arguments,
  --        but its type ‘Text -> Either (ParseErrorBundle s e) Failures -> Result s e’ has only two
  ```

  Not covered: that `checks` are sorted by line. Only `toResult` sorts; no
  code relies on the order, it only decides the order of the report.

### I2. A failure that reaches a formatter never has severity `DLIgnoreC`

`DLIgnoreC` means three things: "rule is off by default" (DL1001, DL3057),
"threshold: none" and `mempty`. Formatters assume it was filtered out and
render it as `""` in their catch-all cases.

- Where: `src/Hadolint/Rule.hs:20-26`, `src/Hadolint/Lint.hs:65-87`
  (`fixSeverity` filters), `Formatter/Format.hs:103-110`,
  `Formatter/Codeclimate.hs:104-111`, `Formatter/TTY.hs:49-56`,
  `Formatter/SonarQube.hs:102-106`, `Formatter/Sarif.hs:160-163`.
- Upheld today: only callers that go through `Hadolint.Lint.analyze` get the
  filter. `Hadolint.Process.run` is exported and does not filter.
- Breaks it:

  ```haskell
  unfiltered :: Configuration -> Dockerfile -> Result Text DockerfileError
  unfiltered cfg df = toResult "Dockerfile" (Right (Hadolint.Process.run cfg df))
  -- DL1001/DL3057 are reported with an empty severity string
  ```

- **Not encoded.** Rules must be able to emit `DLIgnoreC` failures (that is
  how DL1001 and DL3057 are off by default and can be switched on with
  `--error DL3057`), so the encoding needs a second failure type for "after
  the filter", with a severity type that has no "ignore". All nine formatters
  and the formatter specs, which build `CheckFailure` literals, would move to
  the new type. That is a lot of churn to protect one filter that sits in one
  place (`Lint.fixSeverity`).

### I22. `Ord CheckFailure` looks only at the line, `Eq` looks at everything

Anything that orders or de-duplicates failures by `Ord` treats two different
failures on the same line as the same value.

- Where: `src/Hadolint/Rule.hs:87-96`, used by
  `src/Hadolint/Rule/Shellcheck.hs:48-52` (`Set.fromList`) and
  `Formatter/Format.hs:101` (`Seq.unstableSort`).
- Upheld today: not upheld; see "Suspected bugs" B1.
- Breaks it:

  ```haskell
  n :: Int
  n = Set.size (Set.fromList [CheckFailure "SC2086" DLInfoC "a" 3, CheckFailure "SC2164" DLWarningC "b" 3])
  -- n == 1
  ```

- **Not encoded.** The fix is a lawful `Ord` (or no `Ord`, and an explicit
  `sortOn line`). Either one makes ShellCheck report every finding of a `RUN`
  instead of one, which changes hadolint's output, and that is bug B1. Left
  as it is.

### I23. A rule step only ever appends to the failures it was given

`State a` exposes its constructor and both fields, so a step function can drop
or reorder the failures recorded so far.

- Where: `src/Hadolint/Rule.hs:102-105, 162-180, 205-226`;
  `src/Hadolint/Rule/DL3010.hs:27` returns a fresh `emptyState`.
- Upheld today: by convention (`addFail`, `modify`, `replaceWith`).
- Breaks it:

  ```haskell
  check _ st (From _) = st {failures = Seq.empty}   -- forgets every earlier failure of the rule
  ```

- **Not encoded.** Hiding the `State` constructor (pattern synonym for
  reading, `addFail`/`modify`/`replaceWith` for writing) does not close the
  hole: a step can still return `emptyState x`, which is needed for initial
  states and is what DL3010 does. Closing it properly means a different step
  signature (`a -> Instruction -> (a, [CheckFailure])`) and rewriting all 70
  rules. Too much churn for a mistake nobody is likely to make.

---

## Ignore pragmas

### I3. The rule list of an ignore pragma is non-empty and holds rule codes

`parseIgnorePragma` returns `Maybe [Text]`. The parser uses `sepBy1` and
`takeWhile1P`, so a `Just` always carries at least one non-empty name; the three
folds re-check with `Just ignores@(_ : _)` and then wrap each `Text` in
`RuleCode`.

- Where: `src/Hadolint/Pragma.hs:22-51` (three folds), `:53-60` (parsers),
  `:83-89` (`ruleList`, `ruleName`), `src/Hadolint/Rule/DL1001.hs:15-19`.
- Upheld today: by the parser combinators chosen, re-checked by pattern at
  each use; the `_ -> acc` branches silently swallow the impossible `Just []`.
- Breaks it:

  ```haskell
  parseIgnorePragma :: Text -> Maybe [Text]
  parseIgnorePragma _ = Just []        -- type-checks; DL1001 fires, nothing is ignored
  ```

- **Encoded.** `parseIgnorePragma :: Text -> Maybe (NonEmpty RuleCode)`
  (`src/Hadolint/Pragma.hs:84-93`). `ruleList` builds the `NonEmpty` directly
  (one name, then `many` of separator and name, which is what `sepBy1` does),
  and `ruleName` returns a `RuleCode` (`:115-126`). The three folds lost their
  `Just (_ : _)` / catch-all pair and their `fmap RuleCode`.

  ```haskell
  parseIgnorePragma _ = Just []
  -- error: Couldn't match expected type: NonEmpty RuleCode with actual type: [a0]
  ```

### I4. Line ignores and stage ignores are different maps with different lookups

Both are `IntMap (Set RuleCode)`. The first is keyed by the line a pragma
applies to and is read with an exact lookup. The second is keyed by the line
where a stage's ignore set starts and is read with "greatest key strictly
below the line".

- Where: `src/Hadolint/Process.hs:88-97` (`AnalisisResult`), `:109-120`
  (lookups), `:128-133` (construction, positional);
  `src/Hadolint/Pragma.hs:22-42`.
- Upheld today: by field order in the applicative construction and by using
  the right lookup on the right field.
- Breaks it:

  ```haskell
  analyze config =
    AnalisisResult
      <$> Hadolint.Pragma.stageIgnored   -- swapped
      <*> Hadolint.Pragma.ignored        -- swapped
      <*> Hadolint.Pragma.globalIgnored
      <*> Foldl.premap parseShell (failures config)
  ```

- **Encoded.** Two newtypes with unexported constructors, `LineIgnores` and
  `StageIgnores`, each with its one lookup: `ignoredOnLine` and
  `ignoredInStageOf` (`src/Hadolint/Pragma.hs:26-48`). The lookup code moved
  from `Process.run` unchanged. `AnalisisResult` uses the two types
  (`src/Hadolint/Process.hs:87-96`).

  ```haskell
  AnalisisResult
    <$> Hadolint.Pragma.stageIgnored
    <*> Hadolint.Pragma.ignored
  -- error: Couldn't match type ‘StageIgnores’ with ‘LineIgnores’

  wrongLookup :: StageIgnores -> Set.Set RuleCode
  wrongLookup = ignoredOnLine 3
  -- error: Couldn't match type ‘LineIgnores’ with ‘StageIgnores’
  ```

---

## Shell

### I5. The three fields of a `ParsedShell` describe the same script

`parsed` is the ShellCheck parse of `original`, and `presentCommands` is
extracted from `parsed`. Rules read all three and assume they agree.

- Where: `src/Hadolint/Shell.hs:51-55` (type), `:139-158` (`parseShell`, the
  only intended constructor), `:177-199`; `src/Hadolint/Rule/DL4006.hs:37`
  and `src/Hadolint/Rule/DL3042.hs:65` read `original`.
- Upheld today: by convention. The module has no export list, so the
  constructor and the record fields are public.
- Breaks it:

  ```haskell
  lie :: ParsedShell -> ParsedShell
  lie p = p {presentCommands = []}     -- every command-based rule now passes
  ```

- **Encoded.** `Hadolint.Shell` has an export list now and exports
  `ParsedShell` without its constructor (`src/Hadolint/Shell.hs:1-56,
  105-125`). `original` and `presentCommands` are plain functions, not record
  fields, so record update is gone as well. `parseShell` is the only way to
  make a value. DL4006 used the constructor in a pattern and now calls
  `Shell.original`.

  ```haskell
  lie p = p {presentCommands = []}
  -- error: Not in scope: record field ‘presentCommands’

  fake (ParsedShell txt ast _) = ParsedShell txt ast []
  -- error: Illegal term-level use of the type constructor ‘ParsedShell’
  ```

### I6. A `Command`'s `flags` are derived from its `arguments`

`flags` is `getAllFlags arguments`, and a flag's `partId` is the id of the
argument it came from. `getArgsNoFlags`, `dropFlagArg` and `getFlagArg` join the
two lists on that id.

- Where: `src/Hadolint/Shell.hs:38-49`, `:153-158`, `:266-311`.
- Upheld today: `parseShell` builds it that way. `dropFlagArg` deliberately
  returns a command whose `arguments` were filtered but whose `flags` were not.
- Breaks it:

  ```haskell
  c :: Command
  c = Command "apt-get" [CmdPart "install" 1, CmdPart "-y" 2] []   -- "-y" is not a flag here
  ```

- **Not encoded.** An abstract `Command` with a smart constructor would do
  it, but `dropFlagArg` must keep returning the "inconsistent" value (flags of
  the original arguments) or the pip, apt, apk, dnf, npm and pecl rules change
  their results, and `test/Hadolint/ShellSpec.hs` builds `Command` values with
  hand-picked ids to test exactly these functions. A newtype for the ids alone
  was considered and dropped: it would only rewrite the 22 literals in that
  spec.

### I7. "The argument after a flag" may not exist

`getValueId` returns the id of the next argument after a flag, or `maxBound`
when there is none. Callers put the result in a set of ids and rely on
`maxBound` never being a real id.

- Where: `src/Hadolint/Shell.hs:292-311`.
- Upheld today: by the sentinel not colliding with ShellCheck token ids.
- Breaks it:

  ```haskell
  nextArg :: Int -> [CmdPart] -> CmdPart
  nextArg fId args = head [a | a <- args, partId a == getValueId fId args]   -- crashes on `foo -t`
  ```

- **Encoded.** `getValueId :: Int -> [CmdPart] -> Int` is replaced by
  `nextArgId :: Int -> [CmdPart] -> Maybe Int` (`src/Hadolint/Shell.hs:384-392`).
  `dropFlagArg` and `getFlagArg` collect the `Just`s (`:362-382`).

  ```haskell
  nextArg fId args = head [a | a <- args, partId a == nextArgId fId args]
  -- error: Couldn't match expected type ‘Int’ with actual type ‘Maybe Int’
  ```

---

## Inputs and outputs

### I8. An output destination is stdout or a file

`write` takes `[FilePath]` and treats the string `"-"` (also the default when
no `-o` is given) as stdout.

- Where: `src/Hadolint/Formatter.hs:45-68`,
  `src/Hadolint/Config/Commandline.hs:47, 87-95`, `app/Main.hs:50-52`.
- Upheld today: by comparing with `"-"` at the point of use.
- Breaks it:

  ```haskell
  zipWithDef "" TTY paths formats   -- different default: `withFile "" WriteMode` at run time
  ```

- **Encoded.** `data OutputTarget = Stdout | OutputFile FilePath`
  (`src/Hadolint/Formatter/Format.hs:81-91`). `-` is turned into `Stdout`
  once, by `readOutputTarget` in the option parser
  (`src/Hadolint/Config/Commandline.hs:92-99`), so `-o -` behaves as before.
  `CommandlineConfig.output` is `[OutputTarget]` and `write` takes
  `[OutputTarget]` and matches on the constructor
  (`src/Hadolint/Formatter.hs:49-72`). There is deliberately no `IsString`
  instance. Test code: three expected values in
  `test/Hadolint/Config/CommandlineSpec.hs` are written
  `OutputFile "report.log"` instead of `"report.log"`.

  ```haskell
  zipWithDef "" TTY targets formats
  -- error: Could not deduce ‘IsString OutputTarget’ arising from the literal ‘""’
  ```

  Not covered: that the n-th format belongs to the n-th target. Formats come
  from three sources (environment, file, command line) and targets from one,
  so they can only be paired at the point of use, which is what `zipWithDef`
  does.

### I9. There is at least one Dockerfile to lint, and `"-"` means stdin

`runLint` calls `NonEmpty.fromList` on the command line's file list, relying on
`execute` having matched the empty list in an earlier clause. `lintIO` calls
`NonEmpty.fromList` again on the result list, relying on `lint` keeping the
length. The name `"-"` is a sentinel for stdin.

- Where: `app/Main.hs:43-60`, `src/Hadolint/Lint.hs:28-57`.
- Upheld today: by clause order in `execute` and by `lint` being a `fmap`.
- Breaks it:

  ```haskell
  execute cmd config = runLint cmd config   -- drop the `dockerfiles = []` clause: crash at run time
  ```

- **Encoded.** `data DockerfileSource = Stdin | DockerfilePath FilePath`
  (`src/Hadolint/Lint.hs:28-38`), read from the argument by
  `readDockerfileSource` in the option parser
  (`src/Hadolint/Config/Commandline.hs:73-77`). `execute` asks
  `NonEmpty.nonEmpty` once and hands the proof to
  `runLint :: ... -> NonEmpty DockerfileSource -> IO ()` (`app/Main.hs:42-60`).
  `lint` is generic in the container
  (`Traversable t => ... -> t (..) -> t (..)`, `src/Hadolint/Lint.hs:58-69`),
  so `lintIO` returns a `NonEmpty` without converting. Both
  `NonEmpty.fromList` calls are gone. Test code: two expected values in
  `test/Hadolint/Config/CommandlineSpec.hs` are written
  `DockerfilePath "Dockerfile"` instead of `"Dockerfile"`.

  ```haskell
  run :: Configuration -> [DockerfileSource] -> IO (NonEmpty (Result Text DockerfileError))
  run conf files = lintIO conf files
  -- error: Couldn't match expected type: NonEmpty DockerfileSource with actual type: [DockerfileSource]
  ```

  The file name in reports is still the text `-` for stdin, as before.

### I24. The colour switch is a bare `Bool` whose meaning is "no colour"

The same `Bool` travels from `Configuration.noColor` through four functions,
one of which names it `color`.

- Where: `src/Hadolint/Formatter.hs:24-31, 42, 45-58`,
  `src/Hadolint/Formatter/TTY.hs:22-32, 37-47`.
- Upheld today: by every hop passing it on unchanged.
- Breaks it:

  ```haskell
  TTY -> FormatTTY.hWrite handle allResults (not nocolor)
  ```

- **Not encoded.** A `ColorMode` type would do it, but `write` and
  `TTY.formatCheck` are called with a literal `Bool` from `test/Helpers.hs`
  and the formatter specs (`?noColor :: Bool`), so the change would be mostly
  test edits.

---

## Rule state

### I10. ShellCheck rule: `opts` is always `stageOpts ! stageIdx`

The accumulator keeps the current stage's shell options twice: in `opts` and in
the `stageOpts` map under the key `stageIdx`. Every update must write both, and
`stageIdx` must always be a key of `stageOpts`. A later `FROM <alias>` reads the
map copy.

- Where: `src/Hadolint/Rule/Shellcheck.hs:14-22` (type), `:55-190` (ten
  clauses that each rebuild the record).
- Upheld today: by each of the ten clauses doing both updates.
- Breaks it:

  ```haskell
  setShell sh Acc {..} =
    Acc {opts = opts {Shell.shellName = sh}, defaultOpts, stageIdx, stageOpts, stages}
  -- compiles; a stage built `FROM` this one inherits the old shell
  ```

- **Encoded.** The accumulator is rebuilt so that the redundancy does not
  exist (`src/Hadolint/Rule/Shellcheck.hs:14-47, 78-118`):

  ```haskell
  data Acc = Started Stages | Empty
  data Stages = Stages
    { opts :: ShellOpts,                 -- the current stage, the only copy
      defaultOpts :: ShellOpts,
      currentAlias :: Maybe Text,
      finished :: Map Text ShellOpts     -- earlier named stages, first alias wins
    }
  ```

  The current stage's options are copied into `finished` when the next `FROM`
  is read. Stage numbers are gone; the old code only used them to find "the
  first stage with this alias", which is what the map insert with
  `notMember` keeps. Ten clauses became `newStage`, `modifyOpts` and a
  two-clause `shellPragma`. `Empty` is kept because a shell pragma behaves
  differently there (it also sets the default, see B9).

  ```haskell
  setShell sh (Started Stages {..}) =
    Started Stages {opts = Shell.setShell sh opts, defaultOpts, stageIdx, stageOpts, stages}
  -- error: Constructor ‘Stages’ does not have field ‘stageIdx’ (nor ‘stageOpts’):
  -- there is no second copy left to forget
  ```

### I11. DL4001: the set of download tools holds only "curl" and "wget"

The state is an `IntSet` in which `0` stands for curl and `1` for wget; the
rule fires when the set has two elements.

- Where: `src/Hadolint/Rule/DL4001.hs:14-36`.
- Upheld today: by the one list comprehension that produces the numbers.
- Breaks it:

  ```haskell
  [if w == "curl" then 0 else if w == "wget" then 1 else 2 | w <- Shell.findCommandNames args]
  ```

- **Encoded.** `data Downloader = Curl | Wget` and a `Set Downloader`
  (`src/Hadolint/Rule/DL4001.hs:9-45`).

  ```haskell
  downloader _ = Just 2
  -- error: Could not deduce ‘Num Downloader’ arising from the literal ‘2’
  ```

### I12. DL3012 and DL3061: a `Bool` state with a private meaning

DL3012 keeps "a `HEALTHCHECK` was already seen in this stage"; DL3061 keeps "a
`FROM` was already seen". Both are `State Bool`, initialised with `False`.

- Where: `src/Hadolint/Rule/DL3012.hs:8-17`,
  `src/Hadolint/Rule/DL3061.hs:8-21`. (DL4003 and DL4004 already use sum types
  for the same job.)
- Upheld today: by reading the guards carefully.
- Breaks it:

  ```haskell
  check _ st (From _) = st |> replaceWith False   -- DL3061: every instruction now fails
  ```

- **Encoded.** `data HasHealthcheck = HasHealthcheck | NoHealthcheck`
  (`src/Hadolint/Rule/DL3012.hs:7-21`) and
  `data Position = BeforeFirstFrom | AfterFirstFrom`
  (`src/Hadolint/Rule/DL3061.hs:7-25`), matched in the clause heads the way
  DL4003 and DL4004 do.

  ```haskell
  check _ st (From _) = st |> replaceWith False
  -- error: Couldn't match expected type ‘Bool’ with actual type ‘Position’
  ```

### I13. DL3023: the remembered instruction is a `FROM`

The state is `Maybe (Instruction args)` and is meant to hold the last `FROM`.
`aliasMustBe` returns `True` for anything else.

- Where: `src/Hadolint/Rule/DL3023.hs:8-18`, `src/Hadolint/Rule.hs:237-241`.
- Upheld today: by the one clause that stores it.
- Breaks it:

  ```haskell
  check _ st i@(Workdir _) = st |> replaceWith (Just i)   -- the rule goes quiet for the rest of the stage
  ```

- **Encoded.** The state is `Maybe ImageAlias`, the alias of the current
  stage (`src/Hadolint/Rule/DL3023.hs:6-21`). That is the only part of the
  `FROM` the rule ever looked at. `aliasMustBe` in `Hadolint.Rule` has no
  caller left; it stays because the module exports everything.

  ```haskell
  check _ st i@(Workdir _) = st |> replaceWith (Just i)
  -- error: Couldn't match expected type ‘ImageAlias’ with actual type ‘Instruction args1’
  ```

### I14. DL3026: the set of known stage aliases holds aliases

The state is `Set (Maybe ImageAlias)`. Every unnamed stage inserts `Nothing`,
and the lookup always asks for a `Just`.

- Where: `src/Hadolint/Rule/DL3026.hs:18, 41-43`.
- Upheld today: the `Nothing` entries are simply never found.
- Breaks it:

  ```haskell
  doCheck st img = Set.member Nothing st || ...   -- "is there any unnamed stage", not what was meant
  ```

- **Encoded.** The state is `Set ImageAlias`; a stage without alias inserts
  nothing (`src/Hadolint/Rule/DL3026.hs:17-18, 41-43`).

  ```haskell
  doCheck st img = Set.member Nothing st || ...
  -- error: Couldn't match type ‘ImageAlias’ with ‘Maybe a2’
  ```

### I15. DL3026: an allowed registry is a pattern, not a registry

`--trusted-registry` values may be `*`, `*suffix` or `prefix*`. They are stored
as language-docker's `Registry` and matched by
`matchRegistry :: Text -> Text -> Bool`, pattern first.

- Where: `src/Hadolint/Rule/DL3026.hs:44-61`,
  `src/Hadolint/Config/Configuration.hs:36`.
- Upheld today: by argument order at the single call site.
- Breaks it:

  ```haskell
  isRegistryAllowed registry = any (\p -> matchRegistry registry (unRegistry p)) allowed
  ```

- **Encoded, inside the rule.** `data RegistryPattern = AnyRegistry |
  RegistryEndingWith Text | RegistryStartingWith Text | ExactRegistry Text`,
  `toPattern :: Registry -> RegistryPattern` and
  `matchRegistry :: RegistryPattern -> Registry -> Bool`
  (`src/Hadolint/Rule/DL3026.hs:49-81`). The wildcard is interpreted once and
  the two arguments have different types.

  ```haskell
  isRegistryAllowed registry = any (matchRegistry registry) allowedPatterns
  -- error: Couldn't match expected type ‘RegistryPattern’ with actual type ‘Registry’
  ```

  Not changed: `Configuration.allowedRegistries` is still `Set Registry`. The
  configuration specs compare that field with sets of string literals, and
  verbose mode prints the set in `Registry` order.

### I16. DL3033 and DL3041: `stageIdx` is a key of `envs`; `""` means "no alias"

The accumulator numbers stages, keeps `envs :: Map Int (Set Text)` and
`stageAliases :: Map Int Text`, and stores `""` for a stage without alias.

- Where: `src/Hadolint/Rule/DL3033.hs:13-20, 62-68, 112-182`, the same code in
  `src/Hadolint/Rule/DL3041.hs:14-21, 145-213`.
- Upheld today: every clause inserts the key it then points at; `Map.adjust`
  and `fromMaybe` hide a miss.
- Breaks it:

  ```haskell
  newStage _ (Acc i al envs args) = Acc (i + 1) al envs args   -- ENV in the new stage is silently dropped
  ```

- **Not encoded.** The same rebuild as I10 would fit (current stage's
  variables in one field, earlier stages by alias). Unlike I10 there is no
  second copy to keep in sync, a broken key degrades to "no variables known"
  rather than to wrong shell options, and the code exists twice, so the gain
  per line changed is smaller. The `""` alias is safe as long as
  language-docker never yields an empty image name.

### I17. DL3009 and DL3060: a stage is identified by its `BaseImage` value

"Was this `RUN` in the last stage" is decided by comparing `BaseImage` values,
and "no `FROM` seen yet" is represented by a made-up `FROM scratch` image.

- Where: `src/Hadolint/Rule/DL3009.hs:10-17, 44-53, 58-67, 104-107`,
  `src/Hadolint/Rule/DL3060.hs:10-17, 46-54, 59-65, 81-91`.
- Upheld today: not upheld; two stages with the same `FROM` line are the same
  stage to these rules. See "Suspected bugs" B4.
- Breaks it: no code needed, a Dockerfile does it (B4).

- **Not encoded.** The honest encoding keys stages by something unique (the
  line of the `FROM`). That makes two identical `FROM` lines two stages,
  which removes the reports shown in B4, so it changes behaviour.

### I18. DL3002 and DL3066: stage lines and `USER` lines are both `Linenumber`

`Acc StageLine (IntMap UserLine)` maps the line of a stage's `FROM` to the line
of its offending `USER`. Both are aliases of `Int`. DL3066 uses stage line `0`
for "before any `FROM`".

- Where: `src/Hadolint/Rule/DL3002.hs:9-49` (`rememberLine` is declared to
  take a `StageLine` but receives a user line),
  `src/Hadolint/Rule/DL3066.hs:12-19, 44-52, 71-73`.
- Upheld today: by argument order.
- Breaks it:

  ```haskell
  rememberLine line (Acc from m) = Acc from (m |> Map.insert line from)
  ```

- **Not encoded.** Newtypes for the two kinds of line would catch the swap,
  at the price of wrapping and unwrapping around every `IntMap` call in two
  30-line modules whose aliases already say what is meant. The `0` in DL3066
  cannot collide with a real line because lines start at 1.

### I19. DL3042, DL3045, DL3057: stage names and image names share one namespace

These rules key their per-stage maps by `Text`, and use the alias when there is
one and the image name otherwise. Looking up a parent by image name therefore
also finds unrelated earlier stages that used the same image.

- Where: `src/Hadolint/Rule/DL3045.hs:14-24, 44-74`,
  `src/Hadolint/Rule/DL3042.hs:18-25, 77-103`,
  `src/Hadolint/Rule/DL3057.hs:10-19, 27-39, 49-55`.
- Upheld today: not upheld. See "Suspected bugs" B5.
- Breaks it: a Dockerfile does it (B5).

- **Not encoded.** Separate types for "stage alias" and "image name" would
  stop the lookup of a parent by image name from hitting unnamed stages,
  which is exactly the behaviour shown in B5. Encoding it changes results.

### I26. DL3059: `flags` and `count` exist only in the `Acc` constructor

`data Acc = Acc {flags, count} | Empty` gives partial selectors. The second
and third guard call them and rely on the first guard having excluded `Empty`.

- Where: `src/Hadolint/Rule/DL3059.hs:10-13, 28-36`.
- Upheld today: by guard order.
- Breaks it:

  ```haskell
  check line st (Run (RunArgs ar fl))
    | flags (state st) /= fl = ...      -- guard order swapped: "No match in record selector flags"
    | state st == Empty = ...
  ```

- **Encoded.** `data Acc = Acc RunFlags Int | Empty` without field names
  (`src/Hadolint/Rule/DL3059.hs:8-34`). The check is one `case` on the state.

  ```haskell
  case flags (state st) /= fl of ...
  -- error: Variable not in scope: flags :: Acc -> RunFlags
  ```

### I28. DL4006: `pipefail` is always `stages ! current`

The flag for the current stage is kept in `pipefail` and, when the stage has a
name, also in the `stages` map.

- Where: `src/Hadolint/Rule/DL4006.hs:14-18, 51-65`.
- Upheld today: all writes go through `setPipefail`.
- Breaks it:

  ```haskell
  check _ st (Shell _) = st |> modify (\acc -> acc {pipefail = True})   -- child stages do not inherit it
  ```

- **Not encoded.** All writes already go through one seven-line function,
  and the lookup `enterStage` does on the map is needed for inheritance
  anyway. A rebuild like I10 would save one field.

---

## Configuration

### I20. Five adjacent `[RuleCode]` fields, one per severity

`Configuration` and `PartialConfiguration` have 14 positional fields; fields 5-9
are the error, warning, info, style and ignore lists. They are built
positionally in six places.

- Where: `src/Hadolint/Config/Configuration.hs:25-41, 44-60, 62-79, 130-185`,
  `src/Hadolint/Config/Commandline.hs:97-112`,
  `src/Hadolint/Config/Environment.hs:18-34`, `src/Hadolint/Lint.hs:65-87`.
- Upheld today: by counting arguments.
- Breaks it:

  ```haskell
  <*> getOverrideList "HADOLINT_OVERRIDE_WARNING"
  <*> getOverrideList "HADOLINT_OVERRIDE_ERROR"     -- swapped: compiles, errors become warnings
  ```

- **Not encoded.** A `Map DLSeverity [RuleCode]` or one list of pairs would
  remove the positions, but the field names `errorRules` ... `ignoreRules` and
  their `partial` twins are what the configuration, command line, environment
  and config file specs are written against, the YAML keys
  mirror them, and the specs for all four configuration sources name these
  fields in their expected values.

### I21. A `RuleCode` is `DLnnnn` or `SCnnnn`

`RuleCode` wraps any `Text`. The pragma parser only accepts characters from
`DLSC0123456789`, the SARIF formatter decides "dockerfile" or "sh" from the
`DL` prefix, and the config file, environment and command line accept
anything.

- Where: `src/Hadolint/Rule.hs:74-84`, `src/Hadolint/Pragma.hs:86-89`,
  `src/Hadolint/Rule/Shellcheck.hs:198`, `Formatter/Sarif.hs:74-76`,
  `src/Hadolint/Config/Configuration.hs:204, 239-242`,
  `src/Hadolint/Config/Environment.hs:77-81`.
- Upheld today: for codes that hadolint produces, by the literals in the rule
  modules. Not checked for user input.
- Breaks it:

  ```haskell
  code = "DL30O6"   -- letter O: compiles, can never be ignored by a pragma
  ```

- **Not encoded.** Config file, environment and command line accept any text
  as a rule code today (`ignored: [foo]` is legal and harmless), and codes
  must print exactly as written (`DL0001` is not `DL1`). A validated type
  would need an "anything else" case holding the text, which is the current
  newtype again. What could be encoded was: pragma rule names are now
  `RuleCode` from the parser on (I3).

### I25. `DLSeverity` and `OutputFormat` are "last one wins", not monoids

Both have `_ <> b = b` with a `mempty` that is not a right identity
(`x <> mempty == mempty`). Merging configurations relies on never combining
with `mempty`.

- Where: `src/Hadolint/Rule.hs:59-61`, `Formatter/Format.hs:55-59`,
  `src/Hadolint/Config/Configuration.hs:167`.
- Upheld today: `mempty` of these two types is never used in a merge.
- Breaks it:

  ```haskell
  threshold :: DLSeverity
  threshold = DLErrorC <> mempty   -- DLIgnoreC
  ```

- **Not encoded.** The remedy is to delete the two `Monoid` instances (or
  use `Last`), and removing an instance is out of scope here.

### I27. `LabelName` is a `Text` alias; an empty label type means "text"

Label names are passed around as `Text` next to messages and values.
`readEitherLabelType ""` is `Right RawText` because the callers pass the part
after the first `:` and that is `""` when there is no colon.

- Where: `src/Hadolint/Rule.hs:109, 121-130`,
  `src/Hadolint/Config/Commandline.hs:283-287`,
  `src/Hadolint/Config/Environment.hs:103-114`.
- Upheld today: by the callers splitting the string the same way.
- Breaks it:

  ```haskell
  getEmptyLabels :: LabelName -> Pairs -> Pairs
  getEmptyLabels lbl prs = [(l, v) | (l, v) <- prs, v == lbl, Text.null l]   -- name and value mixed up
  ```

- **Not encoded.** A `LabelName` newtype would need `IsString` and
  `FromYAML` to keep the config specs and the YAML reader as they are, and
  would then accept every literal a `Text` does. `""` meaning "text" is how
  `--require-label foo` is read today and has to stay.

---

## Suspected bugs

Found while reading. None of them is fixed. Each was reproduced with the
binary built from the code as found.

**B1. ShellCheck reports at most one finding per `RUN`** (see I22).
`Rule/Shellcheck.hs:49` collects the findings of one `RUN` in a `Set`, and
`Ord CheckFailure` compares the line only.

```dockerfile
FROM debian:12
RUN echo $foo; cd /tmp; echo `ls`
```

Reports only `SC2006`. `SC2086` and `SC2164` are lost.

**B2. `# hadolint stage ignore=` does not cover the next line**
(`Process.hs:117`, strict `<`).

```dockerfile
# hadolint stage ignore=DL3006
FROM debian
```

Still reports `DL3006` on line 2. The same pragma in the middle of a stage
applies to everything after the next line, until the next `FROM`.

**B3. `--failure-threshold none` (or `ignore`) fails like `style`**
(`app/Main.hs:28`, `severity f <= cutoff` with `DLIgnoreC` as the largest
value). `hadolint -t none Dockerfile` exits 1 on any finding.

**B4. DL3009 and DL3060 mix up stages with identical `FROM` lines** (see I17).

```dockerfile
FROM debian:12
RUN apt-get update && apt-get install -y foo=1
FROM debian:12
RUN echo hi
```

Reports `DL3009` on line 2. With `FROM debian:11` on line 1 it does not. Also,
a `RUN apt-get update` before any `FROM` is reported only if the last stage is
a plain `FROM scratch`.

**B5. DL3045, DL3042 and DL3057 let an unnamed stage inherit from an unrelated
earlier stage on the same image** (see I19).

```dockerfile
FROM debian:11
WORKDIR /app
FROM debian:12
COPY foo bar
```

No `DL3045` on line 4. With `FROM alpine:3` on line 1 it is reported. Same
effect for `ENV PIP_NO_CACHE_DIR=1` (DL3042) and `HEALTHCHECK` (DL3057).

**B6. DL3010 forgets extracted archives of earlier stages**
(`Rule/DL3010.hs:27` resets the whole state on `FROM`).

```dockerfile
FROM debian:12
COPY foo.tar.gz /tmp/
RUN tar -xf /tmp/foo.tar.gz
FROM debian:12
RUN echo hi
```

No `DL3010`. Without the last two lines it is reported on line 2.

**B7. DL3000 crashes on a `WORKDIR` shorter than two characters**
(`Rule/DL3000.hs:24`, `Text.index`).

```dockerfile
FROM debian:12
WORKDIR C
```

`hadolint: Data.Text.Internal.Fusion.Common.index: Index too large`, exit 1,
no report at all.

**B8. DL3046 ignores the long form `--uid`** (`Rule/DL3046.hs:27-28`:
`hasUFlag` accepts `uid`, `hasLongUID` only reads `u`).

```dockerfile
FROM debian:12
RUN useradd --uid 1234567 x
```

No `DL3046`. `useradd -u 1234567 x` is reported.

**B9. A `# hadolint shell=` pragma becomes the default for later stages only
if it is the very first thing the ShellCheck rule sees**
(`Rule/Shellcheck.hs:163-190`).

```dockerfile
ARG X=1
# hadolint shell=pwsh
FROM a:1
RUN echo $foo
FROM b:1
RUN echo $foo
```

Reports `SC2086` on lines 4 and 6. With the pragma on line 1 and `ARG` on line
2, nothing is reported.

---

## How the changes were checked

- `cabal build all` gives no warnings; `cabal test` passes (809 examples, 0
  failures). Test code changed in three files, only where a constructor
  changed shape: `Result name (Right checks)` (4 places) and
  `DockerfilePath "..."` / `OutputFile "..."` (5 expected values). No
  expectation changed.
- Behaviour: the binary built before the changes and the one built after
  were run on 2,578 Dockerfiles (every snippet from the rule specs, alone and
  wrapped in one- and three-stage files, plus hand-written multi-stage files
  and the bug reproductions above), each under default options, JSON, a
  command line with overrides, a config file and `--disable-ignore-pragma`;
  every seventh file also under all ten formats, environment variables and
  stdin; plus multi-file runs, `-o` combinations, `-` as input and output,
  missing files and invalid options. About 20,000 invocations; stdout,
  stderr and exit code were byte-identical in all of them (JUnit compared
  without its timestamp).
- Every "error:" quoted in an **Encoded** entry was produced by type-checking
  that snippet against the new code.
- Not checked: `app/embedded.hs` is only built for `wasm32`, which is not
  available here. Its two-line change (I1) was made by hand and has not been
  compiled.
