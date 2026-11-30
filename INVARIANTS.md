# Invariants that types could enforce

Each entry gives an invariant the code depends on that the original types did
not express, so a value breaking it still compiled. The "Where" lines refer to
the code as it was before the changes (step 1). The last bullet of each entry
says whether the invariant is now encoded in a type (step 2) and where.

Summary: encoded I1–I12 (12 of 25); not encoded I13–I25, with reasons.

Behaviour check: the original and the new `hadolint` binaries were run on
441 invocations: every Dockerfile snippet in the test specs (singly and
combined per spec), all ten output formats, `--file-path-in-report`,
configuration files (including a broken one), every `HADOLINT_*` variable,
`--trusted-registry` patterns, `--require-label`, severity overrides,
thresholds, `-o` files and `-o -`, and stdin (`-`). Stdout, stderr, exit
codes and output files were byte-identical (JUnit timestamps masked). The
unit test suite passes (809 examples). The example under each "Encoded"
bullet was compiled against the new code (exported API directly, internal
definitions by compiling a patched copy of the module) and fails with the
quoted error.

---

## I1. The list of Dockerfiles to lint is non-empty

- **Invariant:** `runLint` and `lintIO` are only called with at least one
  Dockerfile path.
- **Where:** `app/Main.hs:46-53` (`runLint`, `NonEmpty.fromList $ dockerfiles cmd`),
  `app/Main.hs:56-60` (`execute`), `src/Hadolint/Lint.hs:28-34`
  (`NonEmpty.fromList (lint config parsedFiles)`).
- **Upheld today:** `execute` has an earlier equation that matches
  `dockerfiles = []` and exits; only then is `runLint` reached, which calls the
  partial `NonEmpty.fromList`. `lintIO` relies on `lint` returning as many
  results as it was given files.
- **If broken:** reordering the equations of `execute`, or calling `runLint`
  from anywhere else, compiles and crashes:
  ```haskell
  main = runLint cmd { dockerfiles = [] } def   -- NonEmpty.fromList: empty list
  ```
- **Encoded.** `runLint` now takes `NonEmpty FilePath` (`app/Main.hs:42-53`);
  `execute` gets it from `NonEmpty.nonEmpty`, so the "no files" case is
  handled where the list is inspected. `lint` is generalised to any
  `Traversable` (`src/Hadolint/Lint.hs:56-71`, `parList` → the equivalent
  `parTraversable`), so `lintIO` maps over the `NonEmpty` it is given and
  both `NonEmpty.fromList` calls are gone. The example is now a type error:
  ```haskell
  runLint cmd (dockerfiles cmd) def
  -- Couldn't match expected type ‘NonEmpty FilePath’ with actual type ‘[String]’
  ```

## I2. A `Result` holds either one parse error or the lint failures, never both

- **Invariant:** for every file, either parsing failed (exactly one
  `ParseErrorBundle`, no checks) or parsing succeeded (no errors, the checks).
- **Where:** `src/Hadolint/Formatter/Format.hs:91-101` (`Result`, `toResult`),
  `app/Main.hs:25-29` (`noFailure`), `app/embedded.hs:49-53` (`doLint`), and
  every formatter, which prints `errors <> checks`
  (`Json.hs:68-72`, `Sarif.hs:127-132`, `Codacy.hs:52-57`, `Codeclimate.hs:121`,
  `SonarQube.hs:80-86`, `JUnit.hs:92-105`, `Checkstyle.hs:62-70`,
  `Gnu.hs:26-28`, `TTY.hs:44-47`).
- **Upheld today:** `toResult` and `doLint` build only the two legal shapes.
  The `Result` constructor is exported and has three independent fields.
- **If broken:** `noFailure` falls through to `False` for a result that has
  errors, but a result with *several* errors, or errors *and* checks, is also
  representable and every formatter happily prints it:
  ```haskell
  Result "Dockerfile" (Seq.fromList [e1, e2]) someChecks  -- compiles
  ```
  JUnit then reports `failures` = errors + checks, and `noFailure` ignores the
  checks' severities entirely.
- **Encoded.** `Result` is now `Result {fileName, outcome :: Outcome s e}`
  with `data Outcome s e = ParseFailure (ParseErrorBundle s e) | Linted Failures`
  (`src/Hadolint/Formatter/Format.hs:107-129`). Formatters read the parts
  through the functions `errors` / `checks` (which return an empty or
  one-element `Seq`, so formatter output is unchanged); `Main.noFailure`
  matches on the two constructors. The tests that build results
  (`test/Helpers.hs`, `test/Hadolint/Formatter/SonarQubeSpec.hs`) now write
  `Result "<string>" (Linted …)` instead of `Result "<string>" mempty …`.
  The example is a compile error:
  ```haskell
  Result "Dockerfile" (Seq.fromList [e1, e2]) someChecks
  -- The function ‘Result’ is applied to three visible arguments,
  -- but its type ‘Text -> Outcome s e -> Result s e’ has only two
  ```

## I3. Output destination `"-"` means standard output

- **Invariant:** an output path of `"-"` is not a file name; it selects
  stdout. A missing path also means stdout.
- **Where:** `src/Hadolint/Formatter.hs:45-58` (`write`, `ziplist = zipWithDef "-" TTY …`,
  `if p == "-" then … stdout`), `src/Hadolint/Formatter.hs:61-68` (`zipWithDef`).
- **Upheld today:** by string comparison with the magic value `"-"`, which is
  also the default injected by `zipWithDef`.
- **If broken:** the sentinel and real file names share one type, so a typo in
  the default compiles and silently writes to a file:
  ```haskell
  ziplist = zipWithDef "_" TTY paths formats  -- creates a file named "_"
  ```
- **Encoded.** `data OutputDestination = Stdout | OutputFile FilePath`
  (`src/Hadolint/Formatter.hs:24-32`). The command-line string is decoded once
  by `outputDestination`; `zipWithDef` is now polymorphic and gets `Stdout`
  as default. `write` keeps its `[FilePath]` parameter (public API, used by
  the tests). The example no longer type-checks:
  ```haskell
  ziplist = zipWithDef "_" TTY (map outputDestination paths) formats
  -- Could not deduce ‘IsString OutputDestination’ arising from the literal ‘"_"’
  ```

## I4. Input path `"-"` means standard input

- **Invariant:** a Dockerfile argument `"-"` is read from stdin and reported
  under the name `"-"`.
- **Where:** `src/Hadolint/Lint.hs:35-41` (`parseFile "-"`).
- **Upheld today:** a pattern match on the literal string.
- **If broken:** any other code that wants to know whether stdin is being
  read has to repeat the literal; misspelling it compiles:
  ```haskell
  readsStdin = any (== "--") files
  ```
- **Encoded.** `data DockerfileSource = Stdin | DockerfilePath FilePath`
  (`src/Hadolint/Lint.hs:44-52`); `"-"` is decoded once by
  `dockerfileSource` and `parseFile` matches on the constructors. Code that
  receives a `DockerfileSource` can not misspell the sentinel:
  ```haskell
  parseFile "--" = do …   -- No instance for ‘Eq DockerfileSource’ arising from the literal ‘"--"’
  ```

## I5. Trusted registries are *patterns*, not registry names

- **Invariant:** each element of `allowedRegistries` is a pattern: `*`
  (anything), `*suffix`, `prefix*` or an exact name. It must be matched with
  `matchRegistry`, never compared with `==`/`Set.member`. An empty set means
  "no restriction".
- **Where:** `src/Hadolint/Config/Configuration.hs:36,141` (fields typed
  `Set.Set Registry`), `:108-114` (pretty printing), `:209` (`coerce` from
  YAML), `src/Hadolint/Config/Environment.hs:83-93`,
  `src/Hadolint/Config/Commandline.hs:214-223`,
  `src/Hadolint/Rule/DL3026.hs:41-60` (`isRegistryAllowed`, `matchRegistry`).
- **Upheld today:** only DL3026 consumes the set, and it re-parses each element
  as text on every check.
- **If broken:** the set has the same type as the registry of an image, so a
  plain membership test compiles and ignores wildcards:
  ```haskell
  isAllowed Image {registryName = Just r} = Set.member r allowed
  -- "*.corp.com" no longer allows "eu.corp.com"
  ```
- **Encoded.** New module `Hadolint.RegistryPattern`
  (`src/Hadolint/RegistryPattern.hs`, added to `hadolint.cabal`) with an
  abstract sum type `RegistryPattern` (`AnyRegistry | RegistrySuffix |
  RegistryPrefix | RegistryExact`, constructors not exported), the smart
  constructor `registryPattern` (total, so every input accepted today is
  still accepted), `matchesRegistry :: RegistryPattern -> Registry -> Bool`
  and an `IsString` instance (so `--trusted-registry`, the tests' string
  literals and `fromString` keep working). `Eq`/`Ord`/`Show`/`Pretty` go
  through the original text, so the set dedups and prints (`--verbose`)
  exactly as before. `allowedRegistries`, `partialAllowedRegistries`, the
  YAML/env readers and `DL3026.rule` use it; `DL3026.matchRegistry` is gone.
  The "empty set means unrestricted" part is not encoded (see below). The
  example is a compile error:
  ```haskell
  isAllowed Image {registryName = Just r} = Set.member r allowed
  -- Couldn't match type ‘RegistryPattern’ with ‘Registry’
  ```
  The empty-set convention is kept: the three configuration sources are
  merged with `Set.union`, and an absent or empty list in any of them must
  keep meaning "no restriction", so a separate "unrestricted" constructor
  would just be `Set.null` under another name.

## I6. The colour flag passed to the TTY formatter means "no colour"

- **Invariant:** the `Bool` threaded from `Configuration.noColor` through
  `write`, `Formatter.hWrite`, `TTY.hWrite` and `TTY.formatCheck` is `True`
  when colours are to be *suppressed*.
- **Where:** `src/Hadolint/Formatter.hs:27,31,42,48,52-58`,
  `src/Hadolint/Formatter/TTY.hs:22-30,38-47`.
- **Upheld today:** by convention only; `TTY.hWrite` even names the parameter
  `color` while it carries `nocolor`.
- **If broken:** an inverted flag compiles:
  ```haskell
  TTY -> FormatTTY.hWrite handle allResults (not nocolor)  -- colours when asked not to
  ```
- **Encoded.** `data ColorMode = WithColor | WithoutColor`
  (`src/Hadolint/Formatter/Format.hs:95-105`) is taken by `Formatter.hWrite`,
  `TTY.hWrite` and `TTY.formatCheck`. `write` still takes the `Bool`
  `--no-color` switch (it mirrors `Configuration.noColor`, and the tests pass
  it) and converts it once with `colorModeFromNoColor`. `test/Helpers.hs`
  calls `formatCheck WithoutColor` instead of `formatCheck True`. The
  example is a compile error:
  ```haskell
  TTY -> FormatTTY.hWrite handle allResults (not nocolor)
  -- Couldn't match expected type ‘ColorMode’ with actual type ‘Bool’
  ```

## I7. A `ParsedShell` is the parse of its own `original` text

- **Invariant:** `parsed` is ShellCheck's parse of `original`, and
  `presentCommands` are the commands found in `parsed`. Rules read different
  fields (DL3042 and DL4006 read `original`, most rules read
  `presentCommands`, `hasPipes` reads `parsed`) and assume they agree.
- **Where:** `src/Hadolint/Shell.hs:51-58` (type, constructor exported because
  the module has no export list), `:139-157` (`parseShell`, the only
  constructor use), `:87` and `:178` (pattern matches),
  `src/Hadolint/Rule/DL4006.hs:38`, `src/Hadolint/Rule/DL3042.hs`
  (`Shell.original`).
- **Upheld today:** only `parseShell` builds values.
- **If broken:**
  ```haskell
  (Shell.parseShell "echo hi") { Shell.original = "curl x | sh" }
  -- DL4006 sees no pipe, DL3042 sees other text than the commands
  ```
- **Encoded.** `Hadolint.Shell` now has an export list that exports the
  type `ParsedShell` without its constructor, and the three parts are plain
  functions `original`, `parsed`, `presentCommands`
  (`src/Hadolint/Shell.hs:1-50,99-114`), so they cannot be used for record
  construction or update. `parseShell` is the only way to build a value.
  `DL4006` uses `Shell.original` instead of matching on the constructor. The
  example is a compile error:
  ```haskell
  (Shell.parseShell "echo hi") { Shell.original = "curl x | sh" }
  -- Not in scope: record field ‘Shell.original’
  ```

## I8. "No following argument" is not an argument id

- **Invariant:** `getValueId` returns the id of the argument that follows a
  flag, or there is none.
- **Where:** `src/Hadolint/Shell.hs:310-311` (`foldl min (maxBound :: Int)`),
  used at `:297` (`dropFlagArg`) and `:307` (`getFlagArg`).
- **Upheld today:** "none" is encoded as `maxBound :: Int`; callers rely on
  no real token id ever being `maxBound`.
- **If broken:** a caller that does arithmetic or comparisons on the result
  compiles and misbehaves for a trailing flag:
  ```haskell
  valueFollowsDirectly fId args = getValueId fId args == fId + 1
  -- or:  [a | CmdPart a i <- args, i <= getValueId fId args]  -- takes everything
  ```
- **Encoded.** `getValueId :: Int -> [CmdPart] -> Maybe Int`
  (`src/Hadolint/Shell.hs:375-379`); `dropFlagArg` and `getFlagArg` keep only
  the `Just` ids. Since no token id was ever `maxBound`, the sets of ids are
  unchanged. The example is a compile error:
  ```haskell
  valueFollowsDirectly fId args = getValueId fId args == fId + 1
  -- Couldn't match expected type ‘Maybe Int’ with actual type ‘Int’
  ```

## I9. DL4001 tracks which download tools were seen, tagged 0 = curl, 1 = wget

- **Invariant:** the state set contains only the tags 0 and 1, with that
  meaning.
- **Where:** `src/Hadolint/Rule/DL4001.hs:3,30-36` (`Set.IntSet`,
  `if w == "curl" then 0 else 1`), `:19-23` (`Set.size … >= 2`).
- **Upheld today:** by the single `if` in `extractCommands`.
- **If broken:** any other integer is a valid member:
  ```haskell
  [ if w == "curl" then 0 else if w == "wget" then 1 else 2 | w <- names ]
  -- `curl` + `aria2c` would now be reported as "use Wget or Curl but not both"
  ```
- **Encoded.** `data Downloader = Curl | Wget` and
  `extractCommands :: ParsedShell -> Set Downloader`
  (`src/Hadolint/Rule/DL4001.hs:30-44`). The example is a compile error:
  ```haskell
  Just downloader <- [toDownloader w], downloader /= 2
  -- No instance for ‘Num Downloader’ arising from the literal ‘2’
  ```

## I10. DL3033/DL3041: a stage without alias is recorded as the empty string

- **Invariant:** `stageAliases` maps a stage index to the stage's alias, with
  `""` standing for "no alias". Lookups by image name rely on no image name
  being empty.
- **Where:** `src/Hadolint/Rule/DL3033.hs:116,134,150,170,175`,
  `src/Hadolint/Rule/DL3041.hs:148,166,182,202,207`.
- **Upheld today:** language-docker never produces an empty image name.
- **If broken:** the sentinel is indistinguishable from data:
  ```haskell
  Map.filter (== imageName image) stageAliases  -- with imageName "" it matches
                                                 -- every unaliased stage
  ```
- **Encoded.** `stageAliases :: Map Int (Maybe Text)` in both rules; an
  unaliased stage is `Nothing`, and the lookup compares with
  `Just (imageName image)`. (language-docker never yields an empty image
  name, so behaviour is unchanged.) The example is a compile error:
  ```haskell
  Map.filter (== imageName image) stageAliases
  -- Couldn't match type ‘Maybe Text’ with ‘Text’
  ```

## I11. DL3049: "no current stage" is the empty stage name

- **Invariant:** `getCurrentStageName` returns `""` when no `FROM` has been
  seen yet; `markSilentByAlias ""` must then be a no-op.
- **Where:** `src/Hadolint/Rule/DL3049.hs:42,79-82`.
- **Upheld today:** `markSilentByAlias` happens to ignore its argument when
  the state is `Empty`, and no alias is ever `""`.
- **If broken:** reordering the two `modify` calls in the `Label` branch, or
  using the name elsewhere, compiles:
  ```haskell
  Set.filter ((== getCurrentStageName st) . aliasText) stages  -- "" matches unaliased
  ```
- **Encoded.** `getCurrentStageName :: State Acc -> Maybe Text`
  (`src/Hadolint/Rule/DL3049.hs:79-84`); the `Label` branch uses
  `maybe id markSilentByAlias`. The example is a compile error:
  ```haskell
  modify (markSilentByAlias (getCurrentStageName state))
  -- Couldn't match expected type ‘Text’ with actual type ‘Maybe Text’
  ```

## I12. Shellcheck rule: `opts` is the entry of `stageOpts` at `stageIdx`

- **Invariant:** in `Acc`, `opts == stageOpts Map.! stageIdx` at all times,
  so `stageIdx` must be a key of `stageOpts`.
- **Where:** `src/Hadolint/Rule/Shellcheck.hs:14-22` (record), `:55-98`
  (`newStage`), `:100-189` (`addVars`, `setShell`, `shellPragma`, each
  updating both fields; `Map.update` silently does nothing if the key is
  missing), `:92-94` (`getIdx [] = 0`, a fallback for a case the `else`
  branch excludes).
- **Upheld today:** every one of the eight `Acc` constructions writes the same
  value into both places by hand.
- **If broken:** forgetting one side compiles:
  ```haskell
  setShell sh Acc {..} = Acc {opts = newOpts, stageOpts, ..}
  -- later stages that inherit via `FROM <alias>` get the old shell
  ```
- **Encoded.** `Acc` now keeps the current stage's options only in `opts`;
  the map is renamed `earlierStageOpts` and holds the stages *before*
  `stageIdx` (`src/Hadolint/Rule/Shellcheck.hs:14-25`). `newStage` files the
  current options under `stageIdx` when it leaves a stage and looks up the
  inherited stage with `Map.lookupMin` (replacing `getIdx`). `addVars`,
  `setShell` and `shellPragma` go through one `modifyOpts`, and the three
  "before the first FROM" states through `beforeFirstStage`
  (`:86-110`). There is no second copy left to forget:
  ```haskell
  modifyOpts f acc@Acc {opts} = acc {opts = f opts, stageOpts = …}
  -- Not in scope: record field ‘stageOpts’
  ```

## I13. DL3033/DL3041: the current stage has an entry in `envs`

- **Invariant:** `envs` has a key for `stageIdx`, otherwise `Map.adjust` in
  `registerEnvs` silently drops the `ENV` names.
- **Where:** `src/Hadolint/Rule/DL3033.hs:122-132`,
  `src/Hadolint/Rule/DL3041.hs:154-164`, and the `Acc` constructions in the
  same files.
- **Upheld today:** every construction that sets `stageIdx` also inserts it
  into `envs`.
- **If broken:**
  ```haskell
  newStage … = Acc {stageIdx = stageIdx + 1, envs, ..}  -- forgets the insert
  -- ENV FOO=1 then `dnf install pkg-${FOO}` is reported as unpinned
  ```
- **Not encoded.** The fix is the same shape as I12 (keep the current
  stage's set apart from earlier stages), but here nothing is stored twice:
  the invariant is only "the key exists", it is set up by the three
  constructions of each file, and the code is duplicated between DL3033
  and DL3041. Doing it well means moving both rules (and their identical
  `newStage`/`registerEnvs`/`registerArg`) onto a shared stage-tracking
  helper. That refactor is bigger than this invariant is worth.

## I14. Reported failures never have severity `DLIgnoreC`

- **Invariant:** after `fixSeverity`, no `CheckFailure` has severity
  `DLIgnoreC`; formatters therefore need only four severities.
- **Where:** `src/Hadolint/Lint.hs:63-87` (filter), and the fallbacks
  `src/Hadolint/Formatter/Format.hs:104-110` (`_ -> ""`),
  `Codeclimate.hs:104-111`, `Sarif.hs:160-163`, `SonarQube.hs:98-106`,
  `TTY.hs:49-56`.
- **Upheld today:** the filter in `fixSeverity`; `Hadolint.Process.run` (also
  exported, used by tests and the embedded build through `analyze`) returns
  unfiltered failures.
- **If broken:** calling a formatter on `Process.run` output compiles and
  prints an empty level, e.g. JSON `"level": ""`.
- **Not encoded.** It would need a separate severity type for reported
  failures (or a phantom index on `CheckFailure`). `CheckFailure` is shared
  by rules, where `DLIgnoreC` is a real default severity (DL1001, DL3057),
  by `Process.run`, `analyze`, the embedded build and the formatters. The
  tests also build `CheckFailure`s and pass them to `write` directly. Every
  formatter and formatter test would change, and the `_ ->` fallbacks would
  only move into a conversion function.

## I15. `DLSeverity` is ordered from most to least severe

- **Invariant:** `DLErrorC < DLWarningC < DLInfoC < DLStyleC < DLIgnoreC`;
  `severity <= threshold` means "at least as severe as the threshold".
- **Where:** `src/Hadolint/Rule.hs:20-26` (derived `Ord`), `app/Main.hs:28`.
- **Upheld today:** by the order of the constructors in the declaration.
- **If broken:** reordering constructors (e.g. alphabetically) compiles and
  inverts `--failure-threshold`.
- **Not encoded.** The order is already in one place, the data
  declaration. A type can't stop someone reordering constructors. A
  hand-written `Ord` or a `severityRank` function would be another place to
  keep in sync, not a type-level guarantee.

## I16. Severity overrides have a fixed precedence

- **Invariant:** a rule code may appear in several of
  `errorRules`/`warningRules`/`infoRules`/`styleRules`/`ignoreRules`; then
  ignore beats all, and error > warning > info > style.
- **Where:** `src/Hadolint/Config/Configuration.hs:26-40,130-145`,
  `src/Hadolint/Lint.hs:69-87`.
- **Upheld today:** by the order of composition in `correctSeverity`.
- **If broken:** reordering the composition compiles and changes which
  override wins.
- **Not encoded.** A `Map RuleCode Severity` would make "one override
  per code" structural, but the precedence would still be a choice made in
  code, now when the map is built. The five list fields are public
  `Configuration` API that the tests set, `--verbose` prints them list by
  list, and the command line, YAML and environment readers produce
  them. The change would be wide for no gain in safety.

## I17. Rule codes are `DLnnnn` or `SCnnnn`

- **Invariant:** codes produced by rules start with `DL` (hadolint) or `SC`
  (ShellCheck); SARIF derives `sourceLanguage` from the prefix. Ignore pragmas
  only accept the characters `DLSC0123456789`.
- **Where:** `src/Hadolint/Rule.hs:74-84` (`RuleCode` wraps any `Text`, has
  `IsString`), `src/Hadolint/Formatter/Sarif.hs:74-76`,
  `src/Hadolint/Pragma.hs:98-101`, `src/Hadolint/Rule/Shellcheck.hs:197-204`.
- **Upheld today:** every rule uses a string literal.
- **If broken:** `code = "dl3000"` compiles; it can then not be ignored by a
  pragma and is labelled as shell code in SARIF.
- **Not encoded.** Configuration, environment and pragmas accept any text
  as a rule code today, and must keep doing so. A validated `RuleCode` would
  therefore need a catch-all constructor (no gain) or would reject input
  that is accepted now. The rules' own codes are literals next to the rule.

## I18. Line numbers are positive, and pragmas address the next line

- **Invariant:** `CheckFailure.line` is ≥ 1. The ignore maps are keyed by
  instruction line; an ignore pragma on line *n* is stored under *n + 1*; a
  stage boundary is a `FROM` line stored with an empty set; key `0` is used by
  `Process` as "before any stage".
- **Where:** `src/Hadolint/Pragma.hs:22-48`, `src/Hadolint/Process.hs:105-122`
  (`0:[x | …]`, `last ls`), `test/Helpers.hs:49-51` (tests check `line > 0`).
- **Upheld today:** language-docker numbers lines from 1.
- **If broken:** a rule reporting `line = 0` compiles; such a failure can
  never be ignored by an inline pragma.
- **Not encoded.** `Linenumber` is a type synonym from language-docker,
  shared by `InstructionPos` and every rule. A positive-line newtype would
  have to be unwrapped at every rule. The `0`/`last` sentinel in
  `Process.stageIgnores` would be replaced by `IntMap.lookupLT`, i.e. by a
  total function rather than by a new type (out of scope); its interaction
  with B3 also needs care.

## I19. `Command.flags` are derived from `Command.arguments`

- **Invariant:** `flags` is `getAllFlags arguments`, and every flag's
  `partId` is the id of an element of `arguments`.
- **Where:** `src/Hadolint/Shell.hs:38-49,150-157,278-312`.
- **Upheld today:** `parseShell` builds commands with `getAllFlags`;
  `dropFlagArg` removes value arguments but keeps `flags` on purpose.
- **If broken:** `Command "rm" [CmdPart "x" 1] []` compiles; `hasFlag` and
  `getArgsNoFlags` then disagree with the arguments.
- **Not encoded.** A smart constructor for `Command` would have to recompute
  `flags`, but `dropFlagArg` deliberately keeps the original flags. The
  tests (`test/Hadolint/ShellSpec.hs`) also build `Command` values with
  hand-written flags, some of which point to ids that are not arguments
  (`Command "useradd" [CmdPart "luser" 1] [CmdPart "l" 0]`). Making the
  type abstract would mean rewriting what those tests exercise.

## I20. The checks of a `Result` are sorted by line

- **Invariant:** formatters print checks in the order stored; `toResult`
  sorts them by line (`CheckFailure`'s `Ord` compares only `line`).
- **Where:** `src/Hadolint/Formatter/Format.hs:97-101`, `app/embedded.hs:58`,
  `src/Hadolint/Rule.hs:95-96`.
- **Upheld today:** both producers call `Seq.unstableSort`.
- **If broken:** building a `Result` directly with unsorted checks compiles
  and changes the output order.
- **Not encoded.** A sorted-by-construction `Result` would sort the
  results the tests build with `Result "<string>" (Linted …)`. Those tests
  expect the checks printed in the order given, so their output would
  change.

## I21. Label schema keys are label names

- **Invariant:** keys of `LabelSchema` are Docker label keys, compared with
  the keys of `LABEL` pairs.
- **Where:** `src/Hadolint/Rule.hs:105,142` (`type LabelName = Text`),
  `src/Hadolint/Rule/DL3049.hs`–`DL3058.hs`.
- **Upheld today:** a type synonym only.
- **If broken:** passing a label *value* where a name is expected compiles.
- **Not encoded.** Label keys come from language-docker as `Text` in
  `Pairs`, and every comparison is between a schema key and such a `Text`.
  A newtype would be unwrapped at each of the ten label rules and gain
  little.

## I22. Boolean configuration switches

- **Invariant:** `noFail`, `noColor`, `verbose`, `strictLabels`,
  `disableIgnorePragma` are five unrelated switches of type `Bool`;
  `Hadolint.Rule.DL3050.rule` takes `strictLabels` positionally.
- **Where:** `src/Hadolint/Config/Configuration.hs:26-40`,
  `src/Hadolint/Process.hs:139,184`, `src/Hadolint/Rule/DL3050.hs`.
- **Upheld today:** by field names.
- **If broken:** `DL3050.rule labelSchema disableIgnorePragma` compiles.
- **Not encoded.** The five switches are public `Configuration` /
  `PartialConfiguration` fields. Tests set them with record updates, and
  each has three readers (CLI, YAML, environment). The only positional use
  is `DL3050.rule labelSchema strictLabels`. A dedicated type there alone
  would be inconsistent, and for all five it is a wide change for little
  gain.

## I23. DL3009/DL3060: a `scratch` image stands for "no `FROM` seen yet"

- **Invariant:** the placeholder `BaseImage "scratch"` used before the first
  `FROM` means "no stage"; `markFailures` compares stages with `==`.
- **Where:** `src/Hadolint/Rule/DL3009.hs:63,66,104-107`,
  `src/Hadolint/Rule/DL3060.hs:64,81-92`.
- **Upheld today:** not upheld — a real `FROM scratch` equals the placeholder
  (see Suspected bugs B5).
- **If broken:** see B5.
- **Not encoded.** Encoding "no stage yet" as `Maybe BaseImage` (or a
  sum type) would stop the placeholder from equalling a real `FROM scratch`.
  That changes the output for the Dockerfile in B5, so it would be a bug
  fix, not a refactoring.

## I24. DL3066/DL3002: stage keys and user lines are both `Linenumber`

- **Invariant:** DL3066 uses stage line `0` for "before any `FROM`"; DL3002
  and DL3066 map a stage's `FROM` line to a `USER` line, both plain `Int`s
  (`type StageLine = Linenumber`, `type UserLine = Linenumber`).
- **Where:** `src/Hadolint/Rule/DL3002.hs:16-23`,
  `src/Hadolint/Rule/DL3066.hs:51,72`.
- **Upheld today:** real lines start at 1, so `0` never clashes.
- **If broken:** `Map.insert line from m` (arguments swapped) compiles.
- **Not encoded.** The `0` key can't clash with a real line, and the
  aliases only document intent. Newtypes for two `IntMap` keys/values
  inside a single rule would add wrapping without catching realistic
  mistakes.

## I25. `ShellOpts.shellName` is a whole shell command line

- **Invariant:** `shellName` holds e.g. `"/bin/sh -c"` or
  `"powershell -command"`, not just the executable; `shellcheck` takes the
  first word for the shebang and matches non-POSIX shells by infix.
- **Where:** `src/Hadolint/Shell.hs:61-75,87-111`,
  `src/Hadolint/Rule/Shellcheck.hs` (`setShell`, `shellPragma`).
- **Upheld today:** by the two producers (SHELL instruction text, shell
  pragma).
- **If broken:** none in practice; the field name is just misleading.
- **Not encoded.** This is a naming problem, not a value that can be
  invalid. Every `Text` is a legal shell command line, and splitting it
  into executable + arguments would change what `shellcheck` matches on
  (`isInfixOf` over the whole line).

---

# Suspected bugs

Not fixed (behaviour is kept as is). Each was reproduced with the original
binary.

- **B1. DL3000 crashes on a one-character relative `WORKDIR`.**
  `isWindowsAbsolute` indexes position 1 without checking the length.
  ```Dockerfile
  FROM ubuntu:20.04
  WORKDIR a
  ```
  → `Data.Text…index: Index too large`, exit 1, no report.

- **B2. DL3021 crashes on an empty quoted `COPY` target.**
  `endsWithSlash` checks `Text.null t` *before* dropping the quotes.
  ```Dockerfile
  FROM ubuntu:20.04
  COPY a b ""
  ```
  → `Data.Text.last: empty input`.

- **B3. `# hadolint stage ignore=…` does not cover the `FROM` line itself.**
  `Process.stageIgnores` only looks at keys `< line`. Failures reported on the
  `FROM` line (DL3006, DL3007, DL3026, DL3049, DL3057, …) are not ignored.
  ```Dockerfile
  # hadolint stage ignore=DL3006
  FROM ubuntu
  RUN true
  ```
  → `DL3006` is still reported.

- **B4. A `# hadolint shell=` pragma before the first `FROM` is only treated
  as the default shell if no `ARG`/`ENV`/`SHELL` precedes it.**
  `shellPragma` sets `defaultOpts` only from the `Empty` state.
  ```Dockerfile
  ARG X=1
  # hadolint shell=powershell
  FROM mcr.microsoft.com/windows/servercore:ltsc2019
  RUN Write-Host $foo
  ```
  → `SC2086` is reported; without the `ARG` line nothing is reported.

- **B5. DL3009/DL3060 confuse "before the first `FROM`" with `FROM scratch`.**
  ```Dockerfile
  RUN apt-get update && apt-get install -y --no-install-recommends foo=1
  FROM scratch
  ```
  → DL3009 on line 1. With `FROM ubuntu:20.04` instead of `FROM scratch`
  DL3009 is not reported.

- **B6. DL3009 records `dockerClean` but never reads it.** The field is set
  by `rememberDockerClean` (when `docker-clean` is removed or packages are
  kept) and is not consulted by `markFailures`; the detection has no effect.

- **B7. A broken configuration file is reported as a Haskell string literal
  and ignored.** `Main.getConfigFromEither` uses `hPrint` (i.e. `show`), so
  the message is printed in quotes with `\n` escapes, and linting continues
  with exit code 0 and an empty configuration.
  ```
  $ printf 'ignored: 5\n' > bad.yaml; hadolint -c bad.yaml Dockerfile
  "Error parsing your config file in  'bad.yaml':\nIt should contain …"
  ```
