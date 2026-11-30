# Invariants that types could enforce

Each entry gives the invariant, where it lives, how it was upheld before this
change, and a short piece of code that compiled before but breaks it. It then
says either **Encoded** (which types were added, plus the example adapted to
the new code, which is now a compile error) or **Not encoded** (and why).

The compile errors were checked by applying each example to a scratch copy of
`src/` and type-checking it with GHC (messages quoted in short form).

| ID  | Invariant                                              | Status      |
|-----|--------------------------------------------------------|-------------|
| I1  | `Result` is a parse error *or* checks                  | Encoded     |
| I2  | Checks in a `Result` are sorted by line                | Not encoded |
| I3  | The Dockerfile list is non-empty                       | Encoded     |
| I4  | Ignore pragmas name at least one rule                  | Encoded     |
| I5  | Trusted registries are patterns, not registries        | Encoded     |
| I6  | Output destination `-` means stdout                    | Encoded     |
| I7  | DL4001 encodes curl/wget as 0/1                        | Encoded     |
| I8  | "No next command part" is `maxBound`                   | Encoded     |
| I9  | DL3033/DL3041: `""` means "no stage alias"             | Encoded     |
| I10 | DL3049: stages are partitioned into good/silent/bad    | Encoded     |
| I11 | DL3057: stages are partitioned into good/bad           | Encoded     |
| I12 | `Ord CheckFailure` agrees with `Eq`                    | Not encoded (bug B3) |
| I13 | Reported failures never have severity `ignore`         | Not encoded |
| I14 | `DLSeverity`: two roles, reversed `Ord`                | Not encoded |
| I15 | Rule codes have a fixed shape                          | Not encoded |
| I16 | `Command.flags` is derived from `Command.arguments`    | Not encoded |
| I17 | Line numbers are bare `Int`s                           | Not encoded |
| I18 | Configuration Booleans/fields are positional           | Not encoded |
| I19 | Shellcheck rule: `opts` mirrors `stageOpts ! stageIdx` | Not encoded |
| I20 | "No FROM yet" placeholder equals `FROM scratch`        | Not encoded (bug B4) |
| I21 | `ShellOpts.shellName` is a command line                | Not encoded |
| I22 | Dockerfile path `-` means stdin                        | Not encoded |

---

## I1. A lint result is either one parse error or a list of checks, never both

- **Invariant**: `Result.errors` held at most one parse error. When it held
  one, `Result.checks` was empty, because a file that did not parse was never
  linted.
- **Where**: `src/Hadolint/Formatter/Format.hs` (`data Result`, `toResult`) and
  `app/Main.hs` (`noFailure`, which read "errors non-empty" as a failure). All
  formatters in `src/Hadolint/Formatter/*.hs` read both fields.
- **Upheld before**: by convention. `toResult` was the only producer in `src`,
  but the constructor was exported, and the test helpers used it directly.
- **If broken**:
  `Result "Dockerfile" (Seq.fromList [err1, err2]) someFailures` type-checked.
  Every formatter would then print two parse errors and the findings for a
  file that never parsed.
- **Encoded**: `Result s e = Result { fileName :: Text, outcome :: Outcome s e }`
  with a new sum type
  `data Outcome s e = ParseFailed (ParseErrorBundle s e) | Linted Failures`
  (`Format.hs`). `errors` and `checks` are now functions derived from
  `outcome`, so the formatters keep their shape. `noFailure` in `Main` now
  matches on `Linted`/`ParseFailed` instead of on empty sequences. The test
  helpers were updated mechanically to
  `Result "<string>" (Linted (Seq.fromList failures))`.
  The example is now a compile error:
  ```haskell
  Result "Dockerfile" (Seq.fromList [err, err]) someFailures
  -- error: Couldn't match expected type: Outcome s0 e0
  --        with actual type: Seq.Seq (ParseErrorBundle Text DockerfileError)
  ```

## I2. The checks in a `Result` are sorted by line

- **Invariant**: `checks` is sorted by line number. The formatters print in
  sequence order.
- **Where**: `src/Hadolint/Formatter/Format.hs` (`toResult`,
  `Seq.unstableSort`), and every formatter.
- **Upheld today**: `toResult` sorts. Nothing else does.
- **If broken**: `Result "f" (Linted (Seq.fromList [failAt 9, failAt 2]))`
  prints line 9 first.
- **Not encoded**: the natural encoding is an abstract `SortedFailures` newtype
  that only `toResult` can build. The formatter tests build results from
  unsorted lists, and their expected outputs are in input order, so I would
  have had to change what those tests expect, which the rules forbid. "Sorted"
  is also defined by the line-only `Ord CheckFailure`, which is itself suspect
  (I12/B3).

## I3. The list of Dockerfiles to lint is non-empty

- **Invariant**: `runLint` and `lintIO` run with at least one file, and `lint`
  returns one result per input.
- **Where**: `app/Main.hs` (`runLint` called `NonEmpty.fromList $ dockerfiles
  cmd`, which was safe only because an earlier `execute` equation matched
  `[]`), and `src/Hadolint/Lint.hs` (`NonEmpty.fromList (lint config
  parsedFiles)`, which was safe only because `lint` preserves length).
- **Upheld before**: by the order of the `execute` equations, and by `lint`
  being a 1:1 comprehension.
- **If broken**: reordering `execute`, or filtering inside `lint`, compiled and
  then crashed at runtime with `NonEmpty.fromList: empty list`.
- **Encoded**: `runLint` now takes `NonEmpty FilePath`. `execute` builds it by
  matching `file : files`, and the `[]` case prints "Please provide a
  Dockerfile" as before. `lint` is now
  `Traversable t => Configuration -> t (Text, Either Error Dockerfile) -> t Result`
  (with `parTraversable`, which is what `parList` is defined as). So `lintIO`
  gets a `NonEmpty` back without `fromList`, and list callers such as the
  tests are unaffected. Now a compile error:
  ```haskell
  execute cmd config = runLint cmd (dockerfiles cmd) config
  -- error: Couldn't match expected type: NonEmpty.NonEmpty FilePath
  --        with actual type: [String]
  return $ lint config (NonEmpty.filter keep parsedFiles)   -- in lintIO
  -- error: Couldn't match type '[]' with 'NonEmpty.NonEmpty'
  ```

## I4. Ignore pragmas name at least one rule

- **Invariant**: a parsed `# hadolint [stage|global] ignore=...` lists at
  least one rule code.
- **Where**: `src/Hadolint/Pragma.hs` (`ruleList` used `sepBy1`, but the
  parsers returned `Maybe [Text]`, so every consumer re-checked with
  `Just ignores@(_ : _)`), and `src/Hadolint/Rule/DL1001.hs`.
- **Upheld before**: by the parser, then checked again by each caller.
- **If broken**: changing `sepBy1` to `sepBy` compiled. `# hadolint ignore=`
  then parsed as `Just []`: the ignore folds would treat it as "no pragma",
  but DL1001 would treat it as a pragma.
- **Encoded**: `parseIgnorePragma`, `parseStageIgnorePragma` and
  `parseGlobalIgnorePragma` (and the internal parsers) return
  `Maybe (NonEmpty Text)`. `ruleList` is written as
  `(:|) <$> ruleName <*> many (sep >> ruleName)`, which is the definition of
  `sepBy1`, so it parses exactly the same text. The `(_ : _)` re-checks are
  gone. Now a compile error:
  ```haskell
  ruleList = Megaparsec.sepBy ruleName ( spaces >> string "," >> spaces )
  -- error: Couldn't match type: [Text] with: NonEmpty Text
  ```

## I5. Trusted registries are glob patterns, not registry names

- **Invariant**: entries of `allowedRegistries` are patterns (`*`,
  `*.example.com`, `example.*`, or a literal). An image's registry is a plain
  name. `matchRegistry` must get the pattern first.
- **Where**: `src/Hadolint/Config/Configuration.hs` (`allowedRegistries`,
  `partialAllowedRegistries`), `src/Hadolint/Config/Environment.hs`,
  `src/Hadolint/Config/Commandline.hs`, and `src/Hadolint/Rule/DL3026.hs`
  (`matchRegistry`).
- **Upheld before**: by argument order. Both roles used language-docker's
  `Registry`, and `matchRegistry :: Text -> Text -> Bool`.
- **If broken**: `matchRegistry registry (unRegistry p)` (swapped) compiled,
  and trusted images were then rejected.
- **Encoded**: new `newtype RegistryPattern = RegistryPattern { unRegistryPattern
  :: Text }` with `IsString` (`src/Hadolint/Rule.hs`, re-exported from
  `Hadolint`). `allowedRegistries`, `partialAllowedRegistries` and
  `DL3026.rule` take `Set RegistryPattern`, and
  `matchRegistry :: RegistryPattern -> Registry -> Bool`. Its `Ord` is the
  `Ord` of the wrapped `Text`, the same as `Registry`'s, so the verbose
  configuration dump lists registries in the same order. Tests that write
  `["docker.io"]` still compile through `IsString`. Now a compile error:
  ```haskell
  isRegistryAllowed registry = any (matchRegistry registry) allowed
  -- error: Couldn't match expected type 'RegistryPattern' with actual type 'Registry'
  ```

## I6. Output destination `"-"` means stdout

- **Invariant**: in the output destination list, `"-"` is a marker for
  stdout, and missing destinations default to it.
- **Where**: `src/Hadolint/Formatter.hs` (`write`, `zipWithDef`).
- **Upheld before**: one string comparison, `if p == "-"`.
- **If broken**: `zipWithDef "stdout" TTY ...` compiled, and wrote a file
  named `stdout`.
- **Encoded**: `data Destination = Stdout | OutputFile FilePath` with
  `toDestination "-" = Stdout`, applied once to the user's `-o` values.
  `zipWithDef` and `writePath` work on `Destination`. The public signature of
  `write` (`[FilePath]`) is unchanged. Now a compile error:
  ```haskell
  ziplist = zipWithDef "stdout" TTY (map toDestination paths) formats
  -- error: Could not deduce 'IsString Destination' arising from the literal '"stdout"'
  writePath ( "-", f ) = ...
  -- error: Could not deduce 'Eq Destination' arising from the literal '"-"'
  ```

## I7. DL4001 encodes "curl" and "wget" as the integers 0 and 1

- **Invariant**: DL4001's `IntSet` held only 0 (curl) and 1 (wget), and
  "both used" was tested as `size >= 2`.
- **Where**: `src/Hadolint/Rule/DL4001.hs`.
- **Upheld before**: `extractCommands` mapped only those two names.
- **If broken**: a third tool with code 2 compiled. `curl` + that tool would
  then trigger "Either use Wget or Curl".
- **Encoded**: `data Downloader = Curl | Wget`, `toDownloader :: Text -> Maybe
  Downloader`, a `Set Downloader` state, and
  `usesBoth s = Curl ∈ s && Wget ∈ s`. Now a compile error:
  ```haskell
  toDownloader "wget" = Just 2
  -- error: No instance for 'Num Downloader' arising from the literal '2'
  ```

## I8. Command-part ids: "no following part" was the sentinel `maxBound`

- **Invariant**: `getValueId` returned the id of the part after a flag, or
  `maxBound :: Int` if there was none. Callers relied on no real part having
  that id.
- **Where**: `src/Hadolint/Shell.hs` (`getValueId`, used by `dropFlagArg` and
  `getFlagArg`).
- **Upheld before**: ShellCheck ids are small.
- **If broken**: arithmetic on the result (`getValueId fId parts + 1`)
  compiled and overflowed.
- **Encoded**: `getValueId :: Int -> [CmdPart] -> Maybe Int`. Both callers
  keep only `Just` ids. Since no real part has id `maxBound`, the sets of ids
  are the same as before. Now a compile error:
  ```haskell
  idsToGet = Set.fromList [getValueId fId arguments + 1 | CmdPart f fId <- flags, f == flag]
  -- error: Couldn't match type 'Maybe Int' with 'Int'
  ```

## I9. DL3033/DL3041: `""` stood for "stage has no alias"

- **Invariant**: in `stageAliases :: Map Int Text`, the empty text marked a
  stage without an `AS` alias. The lookup by `imageName` must never match such
  a stage.
- **Where**: `src/Hadolint/Rule/DL3033.hs` and `src/Hadolint/Rule/DL3041.hs`
  (`Acc`, `registerEnvs`, `registerArg`, `newStage`).
- **Upheld before**: the parser never produces an empty image name.
- **If broken**: a stage with an empty image name would inherit the ENVs of
  the first un-aliased stage.
- **Encoded**: `stageAliases :: Map Int (Maybe ImageAlias)`. `Nothing` means no
  alias, and the lookup is `Map.filter (== Just (ImageAlias (imageName image)))`.
  For any image name the parser can produce, the result is the same as before.
  Now a compile error:
  ```haskell
  stageAliases = Map.singleton 0 (Text.pack "")
  -- error: Couldn't match expected type 'Maybe ImageAlias' with actual type 'Text.Text'
  Map.filter (== imageName image) stageAliases
  -- error: Couldn't match type 'Maybe ImageAlias' with 'Text.Text'
  ```

## I10. DL3049: every stage is in exactly one of good, silent and bad

- **Invariant**: the three `Set StageID`s in `Acc` partitioned the stages
  seen so far.
- **Where**: `src/Hadolint/Rule/DL3049.hs` (`Acc`, `currentStage`, `markGood`,
  `markSilentByAlias`, `markFailure`).
- **Upheld before**: each transition inserted into one set and deleted from
  the others by hand.
- **If broken**: a `markGood` that forgot to delete from `bad` compiled. The
  stage was then both good and reported.
- **Encoded**: `data StageStatus = Good | Silent | Bad` and
  `Acc StageID (Map StageID StageStatus)`. A stage has exactly one status by
  construction. `stagesWith :: StageStatus -> Map … -> Set StageID` gives the
  old sets back, in the same order, so failures are emitted in the same order.
  Now a compile error (the old shape, where the mistake was possible):
  ```haskell
  markGood (Acc stageid good silent bad) = Acc stageid (good |> Set.insert stageid) silent bad
  -- error: The data constructor 'Acc' should have 2 arguments, but has been given 4
  ```

## I11. DL3057: every stage is either good or bad, not both

- **Invariant / where / before**: the same as I10, with two sets, in
  `src/Hadolint/Rule/DL3057.hs` (`currentStage`, `goodStage`).
- **Encoded**: `data StageStatus = Good | Bad` and
  `Acc StageID (Map StageID StageStatus)`. `goodStage` marks the recursively
  found stages and the current stage `Good`. `markFailures` uses
  `stagesWith Bad`. Now a compile error:
  ```haskell
  currentStage _ stageid Empty = Acc stageid Set.empty (Set.singleton stageid)
  -- error: The function 'Acc' is applied to three visible arguments ...
  ```

## I12. `Ord CheckFailure` must agree with `Eq CheckFailure`

- **Invariant**: failures that compare `EQ` should be equal. `Eq` is derived
  over all fields, while `Ord` compares only `line`.
- **Where**: `src/Hadolint/Rule.hs` (`instance Ord CheckFailure`). It matters
  wherever failures go into a `Set` (`Rule/Shellcheck.hs`, `Rule/DL3010.hs`,
  `Rule/DL3049.hs`, `Rule/DL3057.hs`) and in `Format.toResult`'s sort.
- **Upheld today**: not upheld; see bug B3.
- **If broken**: `Set.fromList [sc2086AtLine2, sc2006AtLine2]` has one element.
- **Not encoded**: the fix is to give `CheckFailure` a lawful `Ord` and sort
  with `sortOn line`, perhaps behind a newtype. That would change which
  ShellCheck findings are reported (B3), which is a behaviour change. It is
  listed as a bug instead.

## I13. Reported failures never have severity `ignore`

- **Invariant**: failures that reach a formatter have severity error, warning,
  info or style. `DLIgnoreC` is a valid rule severity ("off by default": DL1001,
  DL3057) and threshold, but it is never reported.
- **Where**: filtered in `src/Hadolint/Lint.hs` (`fixSeverity`). Assumed by
  `Formatter/Format.hs` and `Formatter/Codeclimate.hs` (`severityText`, `_ ->
  ""`) and by `Sarif`/`SonarQube` `toSeverity`.
- **Upheld today**: the filter.
- **If broken**: formatting `Process.run` output without `fixSeverity`
  compiles, and prints `"level": ""`.
- **Not encoded**: it needs either a second failure type for reported findings
  or an index on `CheckFailure`. `CheckFailure` is built in about 70 rule
  modules, compared in the tests, and exported to library users. The cost is
  out of proportion to one filter in one place.

## I14. `DLSeverity` plays two roles, and its `Ord` is reversed

- **Invariant**: as a failure's level and as `failureThreshold`, where
  `ignore`/`none` means "everything fails". The derived `Ord` makes
  `DLErrorC` the smallest, so "at least as severe" is `<=`.
- **Where**: `src/Hadolint/Rule.hs` (`DLSeverity`), `app/Main.hs`
  (`noFailure`), and `Configuration.failureThreshold`.
- **If broken**: `severity f >= cutoff` compiles and inverts `-t`.
- **Not encoded**: there is one comparison site. A separate `Threshold` type
  would change the public `Configuration` and the `FromYAML`/command-line
  parsers for little gain. Making `Ord` "natural" would mean removing or
  changing an instance, which is out of scope.

## I15. Rule codes have a fixed shape and fixed namespaces

- **Invariant**: a `RuleCode` is `DL` + 4 digits or `SC` + digits. SARIF picks
  the source language by the `DL` prefix.
- **Where**: `src/Hadolint/Rule.hs` (`RuleCode`, `IsString`),
  `src/Hadolint/Formatter/Sarif.hs`, `src/Hadolint/Rule/Shellcheck.hs`, and
  `src/Hadolint/Pragma.hs` (`ruleName` accepts any run of `DLSC0-9`).
- **If broken**: `code = "DL300"` in a rule compiles, and the rule can never be
  ignored under its documented name.
- **Not encoded**: the user-facing inputs (config, environment, `--ignore`,
  pragmas) accept any text and silently match nothing. A validating type would
  either reject those inputs (forbidden) or need a third "unknown" case that
  every consumer must handle. Every rule's code is also pinned by its test
  module.

## I16. `Command.flags` is derived from `Command.arguments`

- **Invariant**: `flags = getAllFlags arguments`, with shared `partId`s that
  `getArgsNoFlags`, `getFlagArg` and `dropFlagArg` join on.
- **Where**: `src/Hadolint/Shell.hs` (`Command`, `parseShell`, `getAllFlags`,
  `dropFlagArg`).
- **If broken**: `Command "apt-get" [CmdPart "install" 1] [CmdPart "y" 7]`
  compiles, and its flag joins to nothing.
- **Not encoded**: a smart constructor behind an abstract `Command` would break
  the many rules that pattern-match `Shell.Command name _ _`. It would also
  break `test/Hadolint/ShellSpec.hs`, which builds commands with hand-picked
  flags and ids to test exactly these functions (changing it would change what
  the tests check). `dropFlagArg` also deliberately produces commands whose
  `flags` are no longer `getAllFlags arguments`.

## I17. Line numbers are bare `Int`s

- **Invariant**: `CheckFailure.line`, pragma map keys ("line after the
  comment"), and the DL3002/DL3066 maps are 1-based Dockerfile lines.
- **Where**: `Linenumber = Int` in language-docker, `src/Hadolint/Rule.hs`,
  `src/Hadolint/Pragma.hs`, `src/Hadolint/Process.hs`, and
  `src/Hadolint/Rule/DL3002.hs` (`type StageLine = Linenumber; type UserLine
  = Linenumber`).
- **If broken**: swapping `from` and `line` in DL3002's `rememberLine`
  compiles.
- **Not encoded**: the type comes from language-docker's `InstructionPos`. A
  hadolint newtype would need wrapping at every rule (about 70 modules) and in
  the formatters, and the JSON/XML output depends on its `Show`/`ToJSON`. It is
  not worth that churn.

## I18. The Boolean switches and fields of `Configuration` are positional

- **Invariant**: `noFail`, `noColor`, `verbose`, `strictLabels` and
  `disableIgnorePragma` are unrelated `Bool`s, and `PartialConfiguration` has
  14 fields combined by position (`Semigroup`, `applyPartialConfiguration`,
  `Default`). The TTY formatter's `color` parameter actually carries `noColor`.
- **Where**: `src/Hadolint/Config/Configuration.hs`,
  `src/Hadolint/Formatter/TTY.hs` (`hWrite`, `formatCheck`).
- **If broken**: `(b2 <|> a2)` written as `(b3 <|> a3)` compiles.
- **Not encoded**: newtypes per switch would change the public `Configuration`
  record that the tests and library users build with `def { … = True }`. The
  positional risk is better handled by record syntax, which is not a type
  change.

## I19. Shellcheck rule: `opts` mirrors `stageOpts ! stageIdx`

- **Invariant**: `stageOpts` always has the key `stageIdx`, and
  `opts == stageOpts ! stageIdx`. `Map.update` on a missing key is a silent
  no-op.
- **Where**: `src/Hadolint/Rule/Shellcheck.hs` (`Acc`, `addVars`, `setShell`,
  `shellPragma`, `newStage`).
- **If broken**: a transition that updates `opts` but not `stageOpts`
  compiles, and stages that inherit get stale options.
- **Not encoded**: removing the duplicate field means rewriting all four
  transitions and the inheritance lookup in `newStage`, whose current
  "first match by alias" semantics would have to be reproduced exactly. That
  is a big risk of changing behaviour for a localized invariant.

## I20. "No FROM yet" placeholders look like a real `FROM scratch`

- **Invariant**: the placeholder stage for instructions before the first
  `FROM` should not equal any real stage.
- **Where**: `src/Hadolint/Rule/DL3009.hs` (`emptyImage`) and
  `src/Hadolint/Rule/DL3060.hs` (`scratch`), compared with `from == lastFrom`
  / `from == current`.
- **Upheld today**: not upheld; see bug B4.
- **Not encoded**: `data Stage = BeforeFirstFrom | Stage BaseImage` would make
  the placeholder distinct from `FROM scratch` and so change which lines are
  reported (B4).

## I21. `ShellOpts.shellName` is a command line, not a name

- **Invariant**: `shellName` holds a whole `SHELL` line (`"/bin/sh -c"`). The
  shell pragma stores a bare name there. `extractShell` takes the first word,
  and `nonPosixShells` matches by infix.
- **Where**: `src/Hadolint/Shell.hs` (`ShellOpts`, `shellcheck`) and
  `src/Hadolint/Rule/Shellcheck.hs`.
- **Not encoded**: every consumer only takes the first word or tests by infix,
  which work for both forms. A separate type would only rename the field.

## I22. Dockerfile path `"-"` means stdin

- **Invariant**: the file name `"-"` is a marker for stdin.
- **Where**: `src/Hadolint/Lint.hs` (`lintIO`, `parseFile`).
- **Not encoded**: unlike I6, the marker is never generated by the program. It
  is read in exactly one pattern right at the input boundary, and the same
  `"-"` must be kept as the reported file name. A type would add a conversion
  with no extra safety.

---

# Verification

- `cabal build` and `cabal test`: 809 examples, 0 failures, both before and
  after. The only test change is the mechanical `Result … (Linted …)` in
  `test/Helpers.hs` and `test/Hadolint/Formatter/SonarQubeSpec.hs`.
  `hadolint.cabal` is unchanged.
- Differential test: the original sources were rebuilt in a separate tree and
  both binaries were run on a corpus aimed at the changed code (multi-stage
  labels, HEALTHCHECK inheritance, yum/dnf with ENV/ARG, registries, curl/wget,
  flag values, all pragma kinds, parse errors, stdin, the crash inputs from
  B1). The runs covered all 10 formats, `-o` to files and stdout,
  `--file-path-in-report`, `-t`, overrides, `--verbose`, `--version`, no file,
  missing files, three environment setups, and with and without a
  `.hadolint.yaml`. Over 1224 runs, stdout, stderr, exit codes and output
  files were identical (JUnit timestamps normalised).

---

# Suspected bugs

These were found while reading. They are **not fixed**, and behaviour is
unchanged.

- **B1. DL3000 crashes on a short relative `WORKDIR`.** `isWindowsAbsolute`
  (`src/Hadolint/Rule/DL3000.hs`) calls `Text.index path 0` and `1` without a
  length check.
  ```Dockerfile
  FROM debian:12
  WORKDIR a
  ```
  The result is `hadolint: Data.Text...index: Index too large`, exit 1, and no
  report. `WORKDIR ""` crashes the same way. DL3045 has a safe version of the
  same function.
- **B2. A label schema from the environment beats the command line.**
  `PartialConfiguration`'s `<>` combines `partialLabelSchema` with
  `Map.union` (left-biased). The `Maybe` fields prefer the right-hand side.
  `Main` combines `env <> file <> cli`, so for a label in both, the
  environment wins.
  ```sh
  printf 'FROM debian:12\nLABEL maintainer="bob"\n' > Dockerfile
  HADOLINT_REQUIRE_LABELS=maintainer:text hadolint --require-label maintainer:email Dockerfile
  # exit 0, no DL3058. Without the env var, DL3058 is reported.
  ```
- **B3. Several ShellCheck findings on one `RUN` line collapse into one.**
  `Ord CheckFailure` compares only `line`, and `Rule/Shellcheck.hs` collects
  ShellCheck comments in a `Set`.
  ```Dockerfile
  FROM debian:12
  RUN echo $x `date`
  ```
  Only SC2006 is reported. With the two commands on separate lines, both
  SC2086 and SC2006 are reported.
- **B4. DL3009 (and DL3060) report a pre-`FROM` `RUN` only if the last stage
  is `FROM scratch`.** The placeholder stage is `BaseImage "scratch"`, which
  equals a real `FROM scratch`.
  ```Dockerfile
  RUN apt-get update && apt-get install -y --no-install-recommends foo=1
  FROM scratch
  ```
  With `--ignore DL3061`, this reports DL3009 on line 1. The same file with
  `FROM debian:12` reports nothing.
- **B5. The `--ignore` help text does not match the behaviour.** It says "If
  present, the ignore list in the config file is ignored", but the lists from
  the environment, config file and command line are concatenated
  (`Configuration.hs`, `Semigroup PartialConfiguration`).
- **B6. `verbose` from the config file or the environment does not enable the
  "Configuration file used" message.** Only `--verbose` on the command line
  does (`app/Main.hs`, `getConfigFromFile … (Just True ==
  partialVerbose fromCommandline)`). The later dump of the configuration
  honours all three sources.
