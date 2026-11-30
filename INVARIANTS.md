# Invariants in hadolint that types could enforce

Each entry lists a property the code relies on that the types used today do
not express. Line numbers refer to the code before any change in this
document was made.

Every entry ends with **Encoded** (the type that now enforces it, and the
example from the entry, adapted to the new code, which no longer compiles) or
**Not encoded** (and why). Each "now a compile error" example was checked by
applying it to a copy of the changed sources and type-checking it with GHC.
The error quoted is GHC's.

Summary: I1–I9 are encoded; I10–I21 are not.

The changes do not alter behaviour. The original and the changed `hadolint`
binaries were run on about 1,970 Dockerfiles (the snippets in the test suite
plus extra edge cases), one file at a time and all files at once. The runs
covered every output format, `--file-path-in-report`, failure thresholds,
severity overrides, `--ignore`, label schemas, `--strict-labels`,
`--disable-ignore-pragma`, trusted registries with patterns, a configuration
file, environment variables, `--verbose`, `--version`, no arguments, an
invalid format, a missing file, stdin (`-`) and `-o` files. All 3,986 outputs
(stdout, stderr and exit code) were byte-identical, apart from the JUnit
timestamps, which were masked. The DL3000 crash files from B1 were compared
on their own and also matched. The existing test suite passes (809 examples,
0 failures).

## I1. A `Result` is either one parse error or a list of checks, never both

- **Invariant.** A `Result` describes one file. Either the file failed to
  parse, and there is exactly one parse error and no checks, or it parsed,
  and there are no parse errors and zero or more checks.
- **Where.** `src/Hadolint/Formatter/Format.hs:91-101` (`data Result`,
  `toResult`); `app/embedded.hs:50-53` (builds `Result` by hand); every
  formatter consumes both fields: `Formatter/TTY.hs:45`, `Json.hs:67-72`,
  `Checkstyle.hs:35-40`, `Codacy.hs:50-55`, `Codeclimate.hs:123`,
  `Gnu.hs:26-27`, `JUnit.hs:79-97` (counts `errors` as the `errors` attribute),
  `Sarif.hs:110-115`, `SonarQube.hs:78-84`.
- **Upheld today by.** `toResult` being the only constructor in the library;
  `embedded.hs` copies its logic.
- **If broken.** The record has two independent `Seq` fields, so this compiles
  and produces a report that says the file both failed to parse and was linted:
  ```haskell
  Result "Dockerfile" (Seq.fromList [err1, err2]) someChecks
  ```
- **Encoded.** `Result` in `src/Hadolint/Formatter/Format.hs` is now
  `Result { fileName :: Text, outcome :: Outcome s e }`, with the new sum type
  `data Outcome s e = ParseFailed (ParseErrorBundle s e) | Linted Failures`.
  The formatters read it through `resultErrors` and `resultChecks`, which
  return zero or one error and the checks, so their output order is
  unchanged. `app/embedded.hs`, `app/Main.hs` (`noFailure`) and the two test
  files that build a `Result` (`test/Helpers.hs`,
  `test/Hadolint/Formatter/SonarQubeSpec.hs`, now `Result "<string>" (Linted ...)`)
  were adapted. The example is now a compile error ("The function `Result` is
  applied to three visible arguments, but its type
  `Text -> Outcome s e -> Result s e` has only two"):
  ```haskell
  Left err -> Result file (Seq.fromList [err, err]) Seq.empty
  ```

## I2. The output destination `"-"` means standard output

- **Invariant.** In `Formatter.write`, the output path `"-"` is a placeholder
  for stdout, not a file name. When there are more formats than `-o` paths,
  the missing paths default to that placeholder.
- **Where.** `src/Hadolint/Formatter.hs:52-68` (`write`, `zipWithDef "-"`, the
  comparison `p == "-"`). The same idea for input is in
  `src/Hadolint/Lint.hs:37-39` (`parseFile "-"` reads stdin).
- **Upheld today by.** The literal `"-"` is written in two places of the same
  function and has to match by hand.
- **If broken.** Changing the default in one place compiles and writes the
  report into a file literally called `stdout`:
  ```haskell
  ziplist = zipWithDef "stdout" TTY paths formats   -- but still: if p == "-"
  ```
- **Encoded.** `src/Hadolint/Formatter.hs` has a new type
  `data Destination = StdOut | ToFile FilePath`. The paths from the command
  line are converted once by `toDestination` (`"-"` becomes `StdOut`), and
  `zipWithDef` now takes and returns `Destination`s, so the default and the
  test for it are the same constructor. `write` still takes `[FilePath]`, so
  `-o -` behaves as before. Both examples are now compile errors (no instance
  `IsString Destination`, no instance `Eq Destination`):
  ```haskell
  ziplist = zipWithDef "stdout" TTY (fmap toDestination paths) formats
  _ | dest == "-" -> hWrite stdout f ...
  ```
  The input side (`Lint.parseFile "-"`) is **not encoded**: there the
  placeholder is turned into an action in the same equation it is matched,
  so nothing carries it further.

## I3. The TTY formatter's `Bool` means "no colour"

- **Invariant.** The `Bool` given to `TTY.formatCheck` and `TTY.hWrite` is
  `True` when colour must be *off*.
- **Where.** `src/Hadolint/Formatter/TTY.hs:22-30` (`formatCheck nocolor`),
  `TTY.hs:37-47` (`hWrite handle results color` — the parameter is named
  `color` but carries the no-colour flag and is passed on unchanged to
  `formatCheck`), `src/Hadolint/Formatter.hs:42`.
- **Upheld today by.** Parameter names only, and they disagree with each other.
- **If broken.** Someone who believes the `color` name in `TTY.hWrite` compiles
  this, and colour is switched on exactly when the user asked for `--no-color`:
  ```haskell
  TTY -> FormatTTY.hWrite handle allResults (not nocolor)
  ```
- **Encoded.** `src/Hadolint/Formatter/TTY.hs` has a new type
  `data ColorMode = Colored | NoColor`, used by `formatCheck` and `hWrite`.
  `Formatter.hWrite` converts the `noColor` setting to it in one place.
  `Formatter.write` and `Configuration.noColor` keep their `Bool`, because
  they are what the configuration and the tests pass in. `test/Helpers.hs` now
  calls `formatCheck NoColor` instead of `formatCheck True`. The example is
  now a compile error ("Couldn't match expected type `FormatTTY.ColorMode`
  with actual type `Bool`"):
  ```haskell
  TTY -> FormatTTY.hWrite handle allResults (not nocolor)
  ```

## I4. Trusted registries are patterns, not registry names

- **Invariant.** `allowedRegistries` holds *patterns* (`*`, `*.example.com`,
  `example.*`, or an exact name). The registry of an image is a concrete name.
  `matchRegistry` takes the pattern first and the concrete registry second.
- **Where.** `src/Hadolint/Config/Configuration.hs:36,141,108-114`;
  `src/Hadolint/Config/Commandline.hs:214-223`;
  `src/Hadolint/Config/Environment.hs:83-94`;
  `src/Hadolint/Config/Configuration.hs:200,209` (YAML `trustedRegistries`);
  `src/Hadolint/Rule/DL3026.hs:41-61` (`isRegistryAllowed`, `matchRegistry`);
  `src/Hadolint/Process.hs:139` (passes the set to DL3026).
  `src/Hadolint/Lint.hs:23` has an unused `type TrustedRegistry = Text`.
- **Upheld today by.** Both are stored as `Registry` (from language-docker)
  or unwrapped to `Text`, so nothing tells them apart.
- **If broken.** Swapping the arguments compiles; then the pattern `*.corp.com`
  no longer matches the registry `docker.corp.com`, and the literal string
  `*.corp.com` is searched for inside it instead:
  ```haskell
  isRegistryAllowed registry = any (\p -> matchRegistry registry (unRegistry p)) allowed
  ```
- **Encoded.** `src/Hadolint/Rule.hs` has a new
  `newtype RegistryPattern = RegistryPattern {unRegistryPattern :: Text}`
  (with `IsString`, so the existing tests and `fromString` / `coerce` in the
  configuration readers work unchanged). `matchRegistry` moved there with the
  type `RegistryPattern -> Registry -> Bool`. `allowedRegistries`,
  `partialAllowedRegistries`, the environment reader and `DL3026.rule` use
  `Set RegistryPattern`. The example, adapted, is now a compile error
  ("Couldn't match expected type `RegistryPattern` with actual type `Registry`"):
  ```haskell
  isRegistryAllowed registry = any (\p -> matchRegistry registry p) allowed
  ```
  The unused exported alias `Lint.TrustedRegistry` was left alone, because
  removing it is not a type change for any value in use.

## I5. DL4001 tags downloaders with the numbers 0 and 1

- **Invariant.** In DL4001 the state is an `IntSet` in which `0` means `curl`
  and `1` means `wget`; only those two values may appear.
- **Where.** `src/Hadolint/Rule/DL4001.hs:3,23-26,30-36`.
- **Upheld today by.** A single `if w == "curl" then 0 else 1`.
- **If broken.** Any `Int` fits, so this compiles and makes the rule fire when
  a stage uses only `curl` (two distinct tags for one tool):
  ```haskell
  [ if w == "curl" then 0 else 1 | ... ] <> [ 2 | w == "curl" ]
  ```
- **Encoded.** `src/Hadolint/Rule/DL4001.hs` now uses
  `data Downloader = Curl | Wget` and a `Set Downloader` instead of an
  `IntSet`. The example is now a compile error ("No instance for
  `Num Downloader` arising from the literal `2`"):
  ```haskell
  ] <> Set.fromList [ 2 | w <- Shell.findCommandNames args, w == "curl" ]
  ```

## I6. `Shell.getValueId` returns `maxBound` when there is no value

- **Invariant.** `getValueId` finds the id of the word that follows a flag.
  When there is none it returns `maxBound :: Int`, which callers must treat
  as "no value". This only works because no real token id is `maxBound`.
- **Where.** `src/Hadolint/Shell.hs:292-311` (`dropFlagArg`, `getFlagArg`,
  `getValueId`).
- **Upheld today by.** The sentinel never matches a real id, so the set lookup
  quietly finds nothing.
- **If broken.** A caller that uses the result as an index or compares it
  compiles and treats "no value" as a very large id:
  ```haskell
  hasValue fId = getValueId fId arguments > fId   -- always True, even with no value
  ```
- **Encoded.** `getValueId` in `src/Hadolint/Shell.hs` now returns
  `Maybe Int`; `dropFlagArg` and `getFlagArg` keep only the `Just` values,
  which leaves the same sets as before. The example is now a compile error
  ("Couldn't match expected type `Maybe Int` with actual type `Int`"):
  ```haskell
  hasValue fId = getValueId fId arguments > fId
  ```

## I7. DL3033 / DL3041 use `""` for "this stage has no alias"

- **Invariant.** In `stageAliases :: Map Int Text`, the empty text stands for
  "this stage has no alias", and stage 0 (before the first `FROM`) is entered
  with `""` too. Looking up a parent stage by image name must never match it.
- **Where.** `src/Hadolint/Rule/DL3033.hs:15,116,134,150,170,175`;
  `src/Hadolint/Rule/DL3041.hs:15,148,166,182,202,207`.
- **Upheld today by.** A `FROM` image name is never empty (`FROM ""` keeps the
  quotes in the name).
- **If broken.** A helper that looks up a stage by alias text compiles and
  treats every alias-less stage as the stage called `""`:
  ```haskell
  aliasOf idx = Map.findWithDefault "" idx stageAliases  -- "" is both "missing" and "no alias"
  ```
- **Encoded.** In `src/Hadolint/Rule/DL3033.hs` and
  `src/Hadolint/Rule/DL3041.hs`, `stageAliases` is now
  `Map Int (Maybe Text)`. Stages without an alias, and stage 0, hold
  `Nothing`; the parent lookup compares with `Just (imageName image)`. Since
  an image name is never empty, the results are the same. The example is now
  a compile error ("Couldn't match type `Maybe Text.Text` with `Text.Text`"):
  ```haskell
  aliasOf idx = Map.findWithDefault "" idx stageAliases
  ```

## I8. `runLint` is only called with at least one Dockerfile

- **Invariant.** `runLint` needs a non-empty list of Dockerfiles.
- **Where.** `app/Main.hs:48` (`NonEmpty.fromList $ dockerfiles cmd`),
  `app/Main.hs:55-60` (`execute` handles `[]` in an earlier equation).
- **Upheld today by.** The order of the equations of `execute`.
- **If broken.** Reordering the equations, or calling `runLint` from somewhere
  else, compiles and crashes with `NonEmpty.fromList: empty list` instead of
  printing "Please provide a Dockerfile":
  ```haskell
  execute cmd config = runLint cmd config
  execute CommandlineConfig {dockerfiles = []} _ = putStrLn "Please provide a Dockerfile" >> exitFailure
  ```
- **Encoded.** `runLint` in `app/Main.hs` now takes a
  `NonEmpty FilePath`. `execute` gets it from `NonEmpty.nonEmpty` and prints
  "Please provide a Dockerfile" on `Nothing`, after the `--version` check as
  before. The example, adapted, is now a compile error ("Couldn't match
  expected type: `NonEmpty.NonEmpty FilePath` with actual type: `[String]`"):
  ```haskell
  Just _ -> runLint cmd (dockerfiles cmd) config
  ```

## I9. `lint` returns one result per input file

- **Invariant.** `lintIO` turns the output of `lint` back into a `NonEmpty`,
  which is only safe because `lint` keeps the shape of its input list.
- **Where.** `src/Hadolint/Lint.hs:28-58` (`lintIO`, `lint`).
- **Upheld today by.** `lint` happening to be a `fmap` over the list.
- **If broken.** `lint` has type `[...] -> [...]`, so filtering compiles, and
  `lintIO` crashes when every file is filtered out:
  ```haskell
  lint config parsedFiles = filter (not . null . checks) (gather results)
  ```
- **Encoded.** `lint` in `src/Hadolint/Lint.hs` now has the type
  `Traversable t => Configuration -> t (Text, Either Error Dockerfile) -> t (Result ...)`
  and uses `parTraversable` (which is what `parList` is defined as), so its
  type promises one result per input. `lintIO` passes its `NonEmpty` straight
  through and no longer needs `NonEmpty.fromList`. Existing callers that pass
  a list still compile. The example is now a compile error ("Couldn't match
  type `t` with `[]`"):
  ```haskell
  lint config parsedFiles = filter (const True) (gather results) `Parallel.using` parallelRun
  ```

## I10. A reported failure never has severity `ignore`

- **Invariant.** After `Lint.fixSeverity`, no `CheckFailure` has severity
  `DLIgnoreC`. The formatters rely on this: they map `DLIgnoreC` to an empty
  string or to an arbitrary fallback level.
- **Where.** `src/Hadolint/Lint.hs:65-87` (the filter
  `severity /= DLIgnoreC`); `src/Hadolint/Formatter/Format.hs:103-110`
  (`_ -> ""`); `Formatter/Codeclimate.hs:104-111`; `Formatter/TTY.hs:49-56`;
  `Formatter/Sarif.hs:160-163`; `Formatter/SonarQube.hs:98-106`.
  The rules themselves do emit `DLIgnoreC`, meaning "off by default"
  (`Rule/DL1001.hs`, `Rule/DL3057.hs`).
- **Upheld today by.** One `Seq.filter` in `fixSeverity`.
- **If broken.** Formatting a failure that did not go through `fixSeverity`
  (for example straight from `Hadolint.Process.run`) compiles and prints a
  line with an empty level:
  ```haskell
  FormatJson.render [Result "Dockerfile" mempty (Hadolint.Process.run def ast)]
  ```
- **Not encoded.** A separate severity type for reported failures (without
  an `ignore` case) would have to change `CheckFailure`, which every rule,
  every formatter, `Process.run` (which tests call directly and which returns
  `ignore` failures before `fixSeverity`) and the tests use. The rules
  legitimately produce `DLIgnoreC` ("off by default"), so it would take two
  failure types and a conversion between them. That is a large change for a
  property that one function upholds.

## I11. The constructor order of `DLSeverity` is the severity order

- **Invariant.** The derived `Ord` of `DLSeverity` must go from most severe to
  least severe (`DLErrorC < DLWarningC < DLInfoC < DLStyleC < DLIgnoreC`),
  because the exit code compares severities with `<=`.
- **Where.** `src/Hadolint/Rule.hs:20-26`; `app/Main.hs:25-29` (`noFailure`).
- **Upheld today by.** The order the constructors are written in.
- **If broken.** Reordering the constructors (for example alphabetically)
  compiles and changes the exit code of `--failure-threshold`:
  ```haskell
  data DLSeverity = DLErrorC | DLIgnoreC | DLInfoC | DLStyleC | DLWarningC
  ```
- **Not encoded.** The order is already in a type, the derived `Ord`. A
  hand-written `Ord` or a "rank" function would just restate the same order
  in another place, and the danger (reordering the constructors) stays the
  same. A comment at the type would be the right fix.

## I12. `Ord CheckFailure` is only for sorting, not for sets

- **Invariant.** `Ord CheckFailure` compares only the line number, while `Eq`
  compares every field. The ordering may be used to sort failures by line,
  but not to deduplicate them: two different failures on the same line are
  equal under `compare`.
- **Where.** `src/Hadolint/Rule.hs:87-96`; used to sort in
  `src/Hadolint/Formatter/Format.hs:101` and `app/embedded.hs:56`; used in a
  `Set` in `src/Hadolint/Rule/Shellcheck.hs:47-51`.
- **Upheld today by.** Nothing; see suspected bug B2.
- **If broken.** Compiles today, and already happens:
  ```haskell
  Set.fromList [toFailure line c | c <- Shell.shellcheck options script]
  ```
- **Not encoded.** The ways to encode this (remove `Ord CheckFailure` and
  sort with `sortOn line`, or wrap failures in a newtype whose `Ord` is
  complete before putting them into a `Set`) all change which ShellCheck
  findings are reported, that is, they fix bug B2. The rules say not to.

## I13. The checks in a `Result` are sorted by line

- **Invariant.** The formatters print `checks` in the order they come in, and
  the output is expected to be ordered by line. The rules produce failures
  grouped by rule, so they must be sorted before formatting.
- **Where.** `src/Hadolint/Formatter/Format.hs:101`; `app/embedded.hs:56`.
- **Upheld today by.** `toResult` and `embedded.hs` both call
  `Seq.unstableSort`.
- **If broken.** Building a `Result` from unsorted failures compiles and prints
  them grouped by rule instead of by line:
  ```haskell
  Right ast -> Format.Result file mempty (Hadolint.analyze def ast)
  ```
- **Not encoded.** Sortedness could be enforced by making `Linted`
  abstract behind a constructor function that sorts. The tests build
  `Result`s from hand-written failure lists and check the formatters' output
  in exactly that order, so sorting there would change what the tests check,
  and they may not be changed for that. Building `Result` through `toResult`
  already covers the library.

## I14. The fields of `Configuration` and `PartialConfiguration` are matched by position

- **Invariant.** The *n*-th field of `PartialConfiguration` holds the setting
  for the *n*-th field of `Configuration`. Several neighbouring fields have the
  same type (`Bool`, `Maybe Bool`, `[RuleCode]`), so only their position tells
  them apart.
- **Where.** `src/Hadolint/Config/Configuration.hs:44-79` (`def`,
  `applyPartialConfiguration`), `:150-185` (`Semigroup`, `Monoid`);
  `src/Hadolint/Config/Commandline.hs:97-112`;
  `src/Hadolint/Config/Environment.hs:19-34`.
- **Upheld today by.** Writing the fields in the same order in five places.
- **If broken.** Swapping two lines compiles, and `HADOLINT_NOFAIL=1` then
  turns off colour instead:
  ```haskell
  PartialConfiguration
    <$> isSet "NO_COLOR"
    <*> maybeTruthy "HADOLINT_NOFAIL"
    ...
  ```
- **Not encoded.** The fix is to build these records with field names,
  which is not a type change. A distinct newtype for each of the 14 fields
  would make every reader and every test harder to read for a mistake that
  field names prevent just as well.

## I15. Rule codes have the form `DLnnnn` or `SCnnnn`

- **Invariant.** A `RuleCode` is `DL` or `SC` followed by digits. The SARIF
  formatter picks the source language from the `DL` prefix, and pragmas can
  only name codes made of the characters `DLSC0123456789`.
- **Where.** `src/Hadolint/Rule.hs:74-84` (`newtype RuleCode`, `IsString`);
  `src/Hadolint/Pragma.hs:198-204`; `src/Hadolint/Rule/Shellcheck.hs:198`;
  `src/Hadolint/Formatter/Sarif.hs:74-76`; configuration
  `Config/Configuration.hs:204,239-242`, `Config/Environment.hs:77-81`,
  `Config/Commandline.hs:168-212`.
- **Upheld today by.** Rules write literal codes. Configuration accepts any
  text.
- **If broken.** A typo compiles, and the rule's findings can then never be
  ignored or overridden by their real code:
  ```haskell
  code = "DL300O"   -- letter O
  ```
- **Not encoded.** The configuration, the environment and the command line
  accept any text as a rule code today (for example `--ignore foo` is
  silently accepted), so a smart constructor could not reject anything where
  the input is read. It could only be used for the literals in the rules,
  where a typo is easy to see in review and in the tests of each rule.

## I16. Per-stage maps always have an entry for the current stage

- **Invariant.** In the ShellCheck rule, `opts` equals
  `stageOpts ! stageIdx`, and `stageIdx` is always a key of `stageOpts`. In
  DL3033 / DL3041, `stageIdx` is always a key of `envs`.
- **Where.** `src/Hadolint/Rule/Shellcheck.hs:14-21,55-190` (`Map.update`
  silently does nothing for a missing key);
  `src/Hadolint/Rule/DL3033.hs:112-128`, `DL3041.hs:144-160` (`Map.adjust`).
- **Upheld today by.** Every function that changes `stageIdx` also inserts the
  key, and updates `opts` and `stageOpts` together.
- **If broken.** Forgetting the insert compiles, and later `ENV` / `SHELL` in
  that stage are lost without any error:
  ```haskell
  newStage ... = Acc { stageIdx = stageIdx + 1, stageOpts, .. }  -- no insert
  ```
- **Not encoded.** It would mean restructuring the state of three rules
  (for example a "current stage" field outside the map), which touches their
  whole logic for little gain. Each rule has its own tests that cover the
  stage handling.

## I17. DL3009 / DL3060 use a fake `FROM scratch` before the first `FROM`

- **Invariant.** When a `RUN` comes before any `FROM`, DL3009 and DL3060
  record it against a placeholder `BaseImage` equal to `FROM scratch`. Later
  comparisons with the real last stage must not confuse the placeholder with a
  real `FROM scratch`.
- **Where.** `src/Hadolint/Rule/DL3009.hs:65-67,97-99` (`emptyImage`),
  `:41-49` (`from == lastFrom`); `src/Hadolint/Rule/DL3060.hs:57-58,80-91`
  (`scratch`).
- **Upheld today by.** Nothing; see suspected bug B5.
- **If broken.** Compiles today, and already happens when the last stage is
  `FROM scratch`.
- **Not encoded.** The natural type, `Maybe BaseImage` for "no stage yet",
  stops the placeholder from comparing equal to a real `FROM scratch`. That
  changes the output for the Dockerfile in B5, so it would fix a bug, which
  the rules forbid.

## I18. The three fields of `ParsedShell` describe the same script

- **Invariant.** `parsed` is the ShellCheck parse of `original`, and
  `presentCommands` is extracted from `parsed`.
- **Where.** `src/Hadolint/Shell.hs:51-55,139-158`; the constructor is
  exported because the module has no export list. Rules pattern-match on it
  (`Rule/DL4006.hs:31`, `Rule/Shellcheck.hs` through `Shell.shellcheck`).
- **Upheld today by.** `parseShell` is the only place that builds one.
- **If broken.** This compiles, and rules then see commands that are not in
  the text ShellCheck checks:
  ```haskell
  p { Shell.original = "echo hi" }
  ```
- **Not encoded.** `Hadolint.Shell` has no export list and its constructor
  is matched by rules and the ShellCheck wrapper. Making the type abstract
  would need an export list for the whole module plus a read-only pattern
  synonym. Only `parseShell` builds the value and nothing updates it, so the
  risk is low.

## I19. `CmdPart` means two different things in `arguments` and in `flags`

- **Invariant.** In `Command.arguments`, `arg` is a whole shell word
  (`--target=x`). In `Command.flags`, `arg` is one flag name with the dashes
  removed (`target`, or `x` from `-xf`), and `partId` is the id of the word it
  came from. Only `getAllFlags` may build the second kind.
- **Where.** `src/Hadolint/Shell.hs:38-49,230-311`.
- **Upheld today by.** Convention.
- **If broken.** Mixing the two lists compiles, and `-y` then fails to count as
  the `y` flag:
  ```haskell
  hasAnyFlag fs Command {arguments} = not $ null [f | CmdPart f _ <- arguments, f `elem` fs]
  ```
- **Not encoded.** A separate `Flag` type is the right shape, but
  `test/Hadolint/ShellSpec.hs` builds `Command` values with `CmdPart` flags,
  and only `getAllFlags` builds flags, so the risk is confined to one
  module.

## I20. Line numbers, stage numbers and stage start lines are all bare `Int`

- **Invariant.** Several maps are keyed by `Int`s that mean different things:
  the line a line pragma applies to (`Pragma.ignored`, key = comment line + 1),
  the line where a stage starts (`Pragma.stageIgnored`, `Rule/DL3002.hs`,
  `Rule/DL3066.hs`), or the number of a stage
  (`Rule/Shellcheck.hs`, `Rule/DL3033.hs`, `Rule/DL3041.hs`). DL3066 also uses
  stage line `0` for "before the first `FROM`".
- **Where.** `src/Hadolint/Pragma.hs:137-157`;
  `src/Hadolint/Process.hs:88-123`; `Rule/DL3002.hs:4-11`;
  `Rule/DL3066.hs:4-12,40-50`; `Rule/Shellcheck.hs:14-21`.
- **Upheld today by.** Variable names.
- **If broken.** Looking up a stage map with a line number compiles:
  ```haskell
  Map.lookup line stageOpts   -- line number used as a stage index
  ```
- **Not encoded.** `Linenumber` is a type synonym from language-docker and
  is what `InstructionPos` and `CheckFailure` carry. Separate newtypes for
  "line", "stage start line" and "stage number" would need wrapping and
  unwrapping in about a dozen rules and in the pragma code. That would make
  them harder to read, and each map is local to one rule.

## I21. An empty list of formats means "tty"

- **Invariant.** `Configuration.formats` may be empty, which means one TTY
  report.
- **Where.** `src/Hadolint/Formatter.hs:55,61-68` (`zipWithDef ... TTY`);
  `src/Hadolint/Formatter/Format.hs:55-59` (`Monoid OutputFormat`, `mempty = TTY`);
  `app/Main.hs:38-39` (exit code depends on `formats`).
- **Upheld today by.** The default in `zipWithDef`.
- **If broken.** Code that loops over `formats conf` directly compiles and
  writes nothing when no format was given:
  ```haskell
  mapM_ (\f -> hWrite stdout f ...) (formats conf)
  ```
- **Not encoded.** A `NonEmpty` list of formats would change how the
  configuration sources are merged (they concatenate today, and an empty list
  from one source must not hide another), and the verbose configuration dump
  prints `none` for an empty list. The default is applied in one place, the
  only one that writes output.

# Suspected bugs

These were found while reading the code and were checked against the
unchanged binary. None of them were fixed.

## B1. DL3000 crashes on a one-character or empty relative `WORKDIR`

`isWindowsAbsolute` in `src/Hadolint/Rule/DL3000.hs:22-25` calls
`Text.index path 0` and `Text.index path 1` without checking the length.

```Dockerfile
FROM ubuntu:20.04
WORKDIR a
```

`hadolint` dies with `Data.Text...index: Index too large` and exit code 1.
`WORKDIR ""` crashes the same way.

## B2. Only one ShellCheck finding is reported per `RUN`

`Rule/Shellcheck.hs:47-51` collects the ShellCheck comments for one `RUN`
into a `Set CheckFailure`. `Ord CheckFailure` (`Rule.hs:95-96`) compares only
line numbers, and they are all on the same line, so the set keeps only one of
them.

```Dockerfile
FROM ubuntu:20.04
RUN echo $foo && cd /x
```

Only `SC2164` is reported. Swap the two commands (`RUN cd /x && echo $foo`)
and only `SC2086` is reported. Both apply each time.

## B3. DL3010 forgets earlier stages

`Rule/DL3010.hs:20` resets the state to `emptyState Empty` on every `FROM`,
and the rule only reports in its final step, so archives extracted in an
earlier stage are never reported.

```Dockerfile
FROM ubuntu:20.04 AS a
COPY foo.tar /foo.tar
RUN tar -xf foo.tar
FROM ubuntu:20.04
RUN echo
```

Nothing is reported. Without the last two lines, DL3010 is reported on line 2.

## B4. DL3045 / DL3042 carry state between unrelated stages with the same image

`Rule/DL3045.hs` and `Rule/DL3042.hs` key a stage without an alias by its
image name. A later `FROM` of the same image is treated as building on the
earlier stage and inherits its `WORKDIR` or `PIP_NO_CACHE_DIR`.

```Dockerfile
FROM ubuntu:20.04
WORKDIR /app
FROM ubuntu:20.04
COPY foo bar
```

No DL3045, but the second stage has no `WORKDIR`. With `FROM debian:12` as
the first line, DL3045 is reported on line 3. The DL3042 version:

```Dockerfile
FROM python:3.12
ENV PIP_NO_CACHE_DIR=1
FROM python:3.12
RUN pip install foo==1
```

## B5. DL3009's placeholder stage collides with a real `FROM scratch`

See I17. A `RUN apt-get update` before the first `FROM` is reported only if
the last stage happens to be `FROM scratch`:

```Dockerfile
RUN apt-get update
FROM scratch
```

reports DL3009 on line 1. With `FROM debian:12` instead it does not.

## B6. `--ignore` does not replace the config file's ignore list

The help text of `--ignore` (`Config/Commandline.hs:209-210`) says "If
present, the ignore list in the config file is ignored", but
`applyPartialConfiguration` and the `Semigroup` instance concatenate the
lists. With a config file containing `ignored: [DL3003]`,
`hadolint -c cfg.yaml --ignore DL3006 Dockerfile` still ignores DL3003.

## B7. A `stage ignore` pragma does not cover the `FROM` line under it

`Process.stageIgnores` (`Process.hs:115-120`) only looks at stage keys
strictly before the failing line, so a failure on the `FROM` line itself is
not covered by the `stage ignore` pragma just above it. A plain `ignore`
pragma in the same place does cover it.

```Dockerfile
# hadolint stage ignore=DL3006
FROM ubuntu
RUN echo
```

reports DL3006 on line 2. With `# hadolint ignore=DL3006` it does not.
