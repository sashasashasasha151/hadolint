# Invariants in hadolint

This file lists properties that the code under `src/` and `app/` relies on to
be correct, but that the compiler does not check. Line numbers refer to the
code as it was before any of the changes described under "Encoded".

Each entry gives the invariant, where it lives, how it is upheld today, and
what breaks if it is violated.

## How the changes were checked

- The library, the `hadolint` executable and the unit tests build. All
  809 tests pass, and no test file was changed. A clean build shows no new
  warnings; the only ones left are the six existing `-Wname-shadowing`
  warnings in DL3066.
- I ran the old and new binaries on a corpus and compared the results. The
  corpus has 1,237 Dockerfile snippets taken from the test specs plus 16
  hand-written files: multi-stage builds, pragmas, ShellCheck, labels, parse
  errors, and the crash cases from B2 and B3. Each file was run:
  - in TTY and JSON format;
  - with a config file that sets overrides, ignores, a label schema, strict
    labels, trusted registries and a threshold;
  - with `--disable-ignore-pragma -t error`;
  - in every output format;
  - with `HADOLINT_*` environment variables mixed with CLI options, several
    files and stdin;
  - with `-o` and `-V`.

  I also compared `--help`, no arguments, `--version`, invalid
  `-f`/`-t`/`--require-label` values, a broken config file, `--verbose`
  output and bash completion for `-f`/`-t`. All 5,183 outputs (stdout, stderr
  and exit code) are byte-identical, after masking the timestamps in JUnit
  reports.
- `app/embedded.hs` only builds for wasm32. Its changed function `doLint` was
  typechecked against the new library with `ghc -fno-code`.
- Build options: `-Werror=missing-fields -Werror=incomplete-patterns` were
  added to the library and to `executable hadolint` (not to the tests). No
  dependencies were added. Two modules were added to `exposed-modules`:
  `Hadolint.Rule.Common.StageFlag` and `Hadolint.Rule.Common.StageVars`.
- Library API changes that users of the Haskell library would notice:
  - `Ord CheckFailure` is gone; use `compareByLine` or `sortByLine` instead.
  - `lint` is now polymorphic in any `Traversable`, so lists still work.
  - `DLSeverity`, `LabelType` and `OutputFormat` gained `Enum`/`Bounded`.
  - New exports: `severityName`, `severityRank`, `labelTypeName` and
    `outputFormatName`.

## Pipeline and results

### I1. Failures are reported sorted by line

- **Invariant:** The checks of a file are sorted by line number before any
  formatter sees them. The order of failures on the same line is whatever
  `Seq.unstableSort` produces from the order the rules emitted them in.
- **Where:** `src/Hadolint/Formatter/Format.hs:97-101` (`toResult`),
  `app/embedded.hs:49-56` (`doLint` copies `toResult` by hand),
  `src/Hadolint/Rule.hs:95-96` (the `Ord CheckFailure` instance that the sort
  uses).
- **Upheld by:** `toResult` is the only path from `lint` to the formatters,
  and `embedded.hs` repeats the same `Seq.unstableSort` call.
- **If broken:** Output order changes. The WASM build and the CLI could report
  the same file in different orders.
- **Status:** **Encoded.** `Hadolint.Rule` now exports `compareByLine` and `sortByLine` (`Seq.unstableSortBy compareByLine`), which is exactly what `Seq.unstableSort` did with the old instance. `toResult` uses `sortByLine`, and `app/embedded.hs` now calls `Format.toResult` instead of repeating its body. So there is a single definition of how results are sorted.

### I2. `Ord CheckFailure` must never be used to identify failures

- **Invariant:** `compare` on `CheckFailure` looks only at `line`, but the
  derived `Eq` looks at every field. So `compare a b == EQ` does not imply
  `a == b`. A `CheckFailure` must therefore never be an element of a `Set`, a
  key of a `Map`, or deduplicated with `Ord`, unless dropping every failure
  but one per line is intended.
- **Where:** `src/Hadolint/Rule.hs:95-96` (instance);
  `src/Hadolint/Rule/Shellcheck.hs:48-52` (`Set.fromList` of ShellCheck
  findings); `src/Hadolint/Rule/DL3010.hs:39`,
  `src/Hadolint/Rule/DL3049.hs:48`, `src/Hadolint/Rule/DL3057.hs:44`
  (`Set.map` into `Set CheckFailure`).
- **Upheld by:** Nothing. It is a convention, and the Shellcheck rule already
  breaks it (see bug B1).
- **If broken:** Failures disappear without any warning.
- **Status:** **Encoded.** `instance Ord CheckFailure` is removed (`src/Hadolint/Rule.hs`). `Set CheckFailure`, `Map CheckFailure _` and `Seq.sort` on failures no longer compile, and sorting must name `compareByLine`. The four places that relied on the instance now say what they do. `Shellcheck.rule` keeps the last finding explicitly (`lastMaybe`), with a comment pointing to B1. DL3010, DL3049 and DL3057 fold over the ascending, deduplicated `Set` of line numbers, which is what `Set.map` into `Set CheckFailure` computed.

### I3. `runLint` is only called with at least one Dockerfile

- **Invariant:** `runLint` calls `NonEmpty.fromList` on the list of files.
  That is only safe because the `dockerfiles = []` clause of `execute` comes
  before the catch-all clause.
- **Where:** `app/Main.hs:48`, `app/Main.hs:55-60`.
- **Upheld by:** The order of the pattern clauses.
- **If broken:** Reordering or merging the clauses crashes with
  `NonEmpty.fromList: empty list` instead of printing "Please provide a
  Dockerfile".
- **Status:** **Encoded.** `execute` matches on `NonEmpty.nonEmpty (dockerfiles cmd)`, and `runLint` takes a `NonEmpty FilePath` argument (`app/Main.hs`). The partial `NonEmpty.fromList` is gone, and clause order no longer matters.

### I4. `lint` returns exactly one result per input file

- **Invariant:** `lintIO` turns the list from `lint` back into a `NonEmpty`
  with `NonEmpty.fromList`. That is safe only because `lint` maps over its
  input and keeps its length.
- **Where:** `src/Hadolint/Lint.hs:28-34`, `src/Hadolint/Lint.hs:39-52`.
- **Upheld by:** The list comprehension in `lint` happens to keep the length.
- **If broken:** A crash, or silently lost results, if `lint` ever filtered or
  merged results.
- **Status:** **Encoded.** `lint :: Traversable t => Configuration -> t (Text, Either Error Dockerfile) -> t Result`, using `Parallel.parTraversable` (which is what `parList` is for lists). `lintIO` traverses the `NonEmpty` directly, so the result has the shape of the input by construction, and `NonEmpty.fromList` is gone. Callers that pass lists (the tests) are unaffected.

### I5. The stage-ignore lookup needs a key smaller than every real line

- **Invariant:** `stageIgnores` finds the greatest key in `stageIgnored` that
  is below the failure's line. It does this by taking `last` of
  `0 : [keys < line]`. `last` is safe only because of the `0 :` prefix. The
  result is right only because `SMap.keys` is ascending and because 0 is never
  a key. Keys are pragma lines + 1 (at least 2) and `FROM` lines (at least 1).
- **Where:** `src/Hadolint/Process.hs:115-120`,
  `src/Hadolint/Pragma.hs:31-42`.
- **Upheld by:** The `0 :` prefix, and the fact that language-docker line
  numbers start at 1.
- **If broken:** A crash on `last []`, or the wrong stage's ignore set is
  applied.
- **Status:** **Encoded.** `stageIgnores` uses `SMap.lookupLT line stageIgnored` (`src/Hadolint/Process.hs`). That is total and needs neither the sentinel 0 nor ascending `keys`. Because 0 is never a key, the result is the same for every input. The "strictly below" semantics, which cause B5, are kept as they were.

### I6. Result shape: a parse error, or sorted checks, never both

- **Invariant:** A `Result` has either exactly one parse error and no checks,
  or no errors and a sorted sequence of checks. `Main.noFailure` relies on
  "has errors" meaning the file failed.
- **Where:** `src/Hadolint/Formatter/Format.hs:91-101`,
  `app/Main.hs:25-29`, `app/embedded.hs:49-56`, and every formatter.
- **Upheld by:** `toResult` (and its copy in `embedded.hs`). The constructor
  is public and the tests build `Result` values by hand.
- **If broken:** Reports that mix a parse error with checks. Formatters cope
  with that, but the exit code would ignore the checks.
- **Status:** **Not encoded.** `Result` is a public type that the test suite and library users build directly. All formatters already handle both fields, so a sum type would touch every formatter and the tests for little extra safety. `embedded.hs` now goes through `toResult` (I1), so all of hadolint's own code builds `Result` in one place.

### I7. `DLIgnoreC` failures never reach a formatter

- **Invariant:** Rules use `DLIgnoreC` to mean "off unless overridden" (DL1001,
  DL3057). `fixSeverity` drops every failure whose final severity is
  `DLIgnoreC`. So the formatters never print `DLIgnoreC`, and they map it to
  `""` or to a default through a wildcard `_` branch.
- **Where:** `src/Hadolint/Lint.hs:182-204`;
  `src/Hadolint/Formatter/Format.hs:103-110`,
  `src/Hadolint/Formatter/TTY.hs:52-59`,
  `src/Hadolint/Formatter/Codeclimate.hs:104-111`,
  `src/Hadolint/Formatter/Sarif.hs:158-163`,
  `src/Hadolint/Formatter/SonarQube.hs:97-106`.
- **Upheld by:** `fixSeverity`. The wildcards also mean a new severity
  constructor would be accepted without any warning.
- **If broken:** Reports with an empty severity, or a new severity silently
  printed as the wildcard's value.
- **Status:** **Partly encoded.** Every formatter's match on `DLSeverity` now lists `DLIgnoreC` explicitly instead of `_` (`Format.severityText`, `TTY.colorizedSeverity`, `Codeclimate.severityText`, `Sarif.toSeverity`, `SonarQube.toType`/`toSeverity`). The library is built with `-Werror=incomplete-patterns`, so a new severity constructor is now a compile error in each formatter. The run-time fact that `DLIgnoreC` never reaches them is not encoded: a separate "reported severity" type would ripple through `CheckFailure`, every rule and the public API.

### I8. Severity override precedence is error > warning > info > style

- **Invariant:** If a rule appears in more than one override list, the most
  severe override wins. This comes from the order of composition in
  `correctSeverity`.
- **Where:** `src/Hadolint/Lint.hs:189-193`.
- **Upheld by:** The order of function composition.
- **If broken:** A different severity for rules listed in several override
  lists.
- **Status:** **Not encoded.** It is one local, readable composition. An encoding (for example a priority-ordered list) would not be clearer.

### I9. ShellCheck severities map onto hadolint severities

- **Invariant:** `getDLSeverity` maps ShellCheck's `ErrorC` to `DLErrorC`
  through a wildcard.
- **Where:** `src/Hadolint/Rule/Shellcheck.hs:210-216`.
- **Upheld by:** The wildcard.
- **If broken:** If ShellCheck added a severity, it would silently become an
  error.
- **Status:** **Encoded.** `getDLSeverity` lists `ShellCheck.Interface.ErrorC` explicitly. With `-Werror=incomplete-patterns`, a new ShellCheck severity is a compile error instead of silently becoming an error.

## Configuration

### I10. Positional constructors of the configuration records must agree

- **Invariant:** `Configuration` (14 fields) and `PartialConfiguration`
  (14 fields) are built positionally in six places. Many fields share a type:
  5 × `[RuleCode]`, 5 × `Maybe Bool` / `Bool`. So the argument order in every
  place must match the declaration order.
- **Where:** `src/Hadolint/Config/Configuration.hs:44-60` (`def`),
  `:62-79` (`applyPartialConfiguration`), `:150-167` (`Semigroup`),
  `:169-185` (`Monoid`); `src/Hadolint/Config/Environment.hs:18-34`;
  `src/Hadolint/Config/Commandline.hs:97-112`.
- **Upheld by:** Careful counting.
- **If broken:** Swapping two fields of the same type compiles. For example,
  `--warning` rules could become error rules, or `HADOLINT_NOFAIL` could set
  `strict-labels`.
- **Status:** **Encoded.** All six places now use named fields: `def`, `applyPartialConfiguration` (with `override` and `append` helpers), `Semigroup` (with `later` and `both` helpers), `Monoid` and `OverrideConfig` in `Configuration.hs`; `getConfigFromEnvironment` (a `do` block); `parseCommandline` and `parseConfiguration` (`ApplicativeDo`, so the options keep their order in `--help`, checked byte for byte). The library and the executable are built with `-Werror=missing-fields`, so a forgotten field is an error, and a swap needs a visibly wrong field name.

### I11. Merge semantics of configuration sources

- **Invariant:** For scalar options, the later source wins: environment, then
  config file, then command line (`b <|> a`). List options are concatenated.
  `partialFailureThreshold` is merged with `a14 <> b14` on
  `Maybe DLSeverity`. That gives "later wins" only because
  `Semigroup DLSeverity` is defined as `_ <> s2 = s2`.
- **Where:** `src/Hadolint/Config/Configuration.hs:150-167`,
  `src/Hadolint/Rule.hs:59-61`, `app/Main.hs:72-75`.
- **Upheld by:** The `Semigroup DLSeverity` instance.
- **If broken:** Changing `Semigroup DLSeverity` (for example to "most
  severe") silently changes which failure threshold wins.
- **Status:** **Encoded.** `partialFailureThreshold` is merged with `later`, like every other scalar option (`field b <|> field a`). It no longer depends on `Semigroup DLSeverity` at all, and the merge rule of each field is visible by name: `later` or `both`.

### I12. Boolean command-line flags must be `Nothing` when absent

- **Invariant:** Every boolean CLI flag must parse to `Nothing` when it is not
  given, so that it does not override the environment or the config file. The
  comment in the source says this is upheld by writing
  `optional (flag' True ...)` and never `switch`.
- **Where:** `src/Hadolint/Config/Commandline.hs:114-143`,
  `:238-254`.
- **Upheld by:** A comment and repetition (five copies of the same pattern).
- **If broken:** Using `switch` for a new flag compiles, because the field
  type would just change. A misplaced `fmap Just` makes the flag always
  `Just False`, which silently overrides `HADOLINT_*` variables and config
  files.
- **Status:** **Partly encoded.** A single helper `optionalFlag :: Mod FlagFields Bool -> Parser (Maybe Bool)` builds all five optional boolean flags. The `Maybe Bool` field type already rules out `switch`. What is not prevented is someone writing `Just <$> switch ...` by hand.

### I13. `DLSeverity` order is the declaration order of its constructors

- **Invariant:** `Ord DLSeverity` is derived, so
  `DLErrorC < DLWarningC < DLInfoC < DLStyleC < DLIgnoreC` follows only from
  the order in which the constructors are written. `noFailure` uses
  `severity <= cutoff` to mean "at least as severe as the threshold".
- **Where:** `src/Hadolint/Rule.hs:20-26`, `app/Main.hs:25-29`.
- **Upheld by:** The order of the constructor declarations.
- **If broken:** Reordering the constructors (for example alphabetically)
  inverts `--failure-threshold` and changes exit codes.
- **Status:** **Encoded.** `Ord DLSeverity` is written by hand as `compare` on `severityRank`, an exhaustive function. Reordering the constructors no longer changes the order, and adding one is a compile error until it is ranked. `Enum`/`Bounded` are derived only to list all values (I14).

### I14. Names of severities, label types and output formats

- **Invariant:** For each of these enumerations, the parser and the printer
  must use the same names, and the copies of each table must agree.
  - `readEitherSeverity` and `readMaybeSeverity` are two copies of one table
    (`Rule.hs:41-57`). `Pretty DLSeverity` (`:66-71`) prints the same names.
  - `readEitherLabelType` (`Rule.hs:121-130`) and `Pretty LabelType`
    (`:142-149`).
  - `readMaybeOutputFormat` (`Format.hs:77-88`) and `Pretty OutputFormat`
    (`Format.hs:43-53`).
  - The completion lists and help texts in
    `src/Hadolint/Config/Commandline.hs:151-165` and `:263-274`.
- **Upheld by:** Hand-maintained duplicates.
- **If broken:** `--verbose` prints a configuration that cannot be read back,
  or the environment and the CLI accept different spellings. This has already
  happened once: the completion list lacks `gnu` (bug B7).
- **Status:** **Encoded.**
  - Each enumeration has one exhaustive name function: `severityName`, `labelTypeName` (`Rule.hs`) and `outputFormatName` (`Format.hs`, exported).
  - The parsers (`readMaybeSeverity`, `readEitherSeverity`, `readEitherLabelType`, `readMaybeOutputFormat`) and the `Pretty` instances are derived from these name functions over `[minBound .. maxBound]`. Only the aliases (`none`, and `""` for `text`) are listed separately.
  - `readEitherSeverity` is defined through `readMaybeSeverity`, so the two can no longer drift apart.
  - Not encoded: the hand-written completion lists and help texts in `Commandline.hs`. Deriving them would add `gnu` to the completion list (B7), which changes output.

## Rules

### I15. `CheckFailure {..}` picks up local bindings by name

- **Invariant:** Most rules build failures with `CheckFailure {..}`
  (RecordWildCards). That only works if each rule's `where` block binds
  `code`, `severity` and `message` under exactly those names, and the step
  function binds `line`.
- **Where:** Every `src/Hadolint/Rule/DL*.hs` (for example
  `DL3002.hs:21-36`, `DL3009.hs:27-53`).
- **Upheld by:** Naming convention. A missing or misnamed binding only gives
  the `-Wmissing-fields` warning, which is not an error.
- **If broken:** The field becomes bottom, and hadolint crashes when a
  formatter forces it.
- **Status:** **Encoded.** The library and the executable are built with `-Werror=missing-fields`. A rule whose `CheckFailure {..}` cannot find a `code`, `severity`, `message` or `line` binding now fails to compile instead of crashing at run time.

### I16. `veryCustomRule` done-callbacks must keep the step failures

- **Invariant:** The final callback receives the accumulated `State` and has
  to return all failures, including those the step function added with
  `addFail`. DL3009 and DL3060 ignore `failures st` when the state is `Acc`.
  That is correct only because their step functions never call `addFail`.
- **Where:** `src/Hadolint/Rule.hs:216-226`,
  `src/Hadolint/Rule/DL3009.hs:45-54`, `src/Hadolint/Rule/DL3060.hs:46-54`.
- **Upheld by:** Convention.
- **If broken:** Adding an `addFail` in the step of DL3009 or DL3060 would
  silently lose those failures.
- **Status:** **Not encoded.** It would need a different `veryCustomRule` API (for example a done callback that only adds failures). That changes how every lookahead rule is written, and today the two rules concerned are correct.

### I17. Rule registry: codes, modules and the list in `Process`

- **Invariant:**
  - Each rule module must be imported in `Process` and listed in
    `failures`, and must also be listed in `hadolint.cabal`.
  - Its code is a literal string that matches the module name and is unique.
  - Codes must use only the characters `DLSC0123456789`, or an inline pragma
    cannot ignore them.
  - The SARIF formatter decides the source language by the `DL` prefix.
  - The order of the list decides the emission order, and so (through I1)
    the tie order of failures on the same line.
- **Where:** `src/Hadolint/Process.hs:1-86,138-212`,
  `src/Hadolint/Pragma.hs:86-89`, `src/Hadolint/Formatter/Sarif.hs:74-76`,
  `hadolint.cabal`.
- **Upheld by:** Convention.
- **If broken:** A rule that never runs, two rules with the same code, a rule
  that cannot be ignored inline, or reordered output.
- **Status:** **Not encoded.** The list of rules, the cabal module list and the code strings could only be tied together with Template Haskell or code generation, which would make adding a rule harder rather than easier. Duplicate or misspelled codes are a test-suite concern.

### I18. DL3023's state only ever holds a `FROM` instruction

- **Invariant:** The state is a `Maybe (Instruction args)` but only ever holds
  `Just (From _)`. `aliasMustBe` returns `True` for any non-`FROM`
  instruction.
- **Where:** `src/Hadolint/Rule/DL3023.hs:7-16`.
- **Upheld by:** The single `replaceWith (Just f)` call, which is guarded by
  the `From` pattern.
- **If broken:** Storing any other instruction silently disables the check.
- **Status:** **Encoded.** DL3023's state is now `Maybe BaseImage`, filled from the `From` pattern. It cannot hold any other instruction.

### I19. Stage-flag tracking in DL3042 and DL3045 must stay identical

- **Invariant:** Both rules track a boolean per build stage that is inherited
  by stages built `FROM` a previous stage. They use identical copies of
  `Stage`, `Acc`, `rememberStage` and the "flag the current stage" logic.
- **Where:** `src/Hadolint/Rule/DL3042.hs:14-23,75-111`,
  `src/Hadolint/Rule/DL3045.hs:14-24,44-78`.
- **Upheld by:** Copy and paste.
- **If broken:** A fix to stage inheritance in one rule and not the other
  makes the two rules disagree on the same multi-stage Dockerfile.
- **Status:** **Encoded.** The logic now lives once, in the new module `Hadolint.Rule.Common.StageFlag`. It is abstract and exports `noStage`, `enterStage`, `setFlag` and `isFlagSet`. DL3042 and DL3045 use it. Their private `Stage`/`Acc` types and functions are gone.

### I20. Stage-variable tracking in DL3033 and DL3041 must stay identical

- **Invariant:** Both rules track ARG and ENV names per stage to decide
  whether `${VAR}` counts as a pinned version. Their `Acc`, `registerEnvs`,
  `registerArg`, `newStage` and `envDefined` are character-for-character
  copies (apart from whitespace).
- **Where:** `src/Hadolint/Rule/DL3033.hs:13-20,62-72,107-181`,
  `src/Hadolint/Rule/DL3041.hs:228-236,280-290,360-430`.
- **Upheld by:** Copy and paste.
- **If broken:** yum and dnf pinning would treat variables differently.
- **Status:** **Encoded.** The shared code now lives once, in the new module `Hadolint.Rule.Common.StageVars` (`Acc`, `noStage`, `registerEnvs`, `registerArg`, `newStage`, `envDefined`). DL3033 and DL3041 import it. `isVersionChar` is not shared: it differs on purpose (dnf also allows `*`).

### I21. DL4001 encodes "curl" as 0 and "wget" as 1

- **Invariant:** The state is an `IntSet` where 0 means curl and 1 means wget.
  "Both tools were used in this stage" is `size >= 2`. That is only right
  while those are the only two values.
- **Where:** `src/Hadolint/Rule/DL4001.hs:19-36`.
- **Upheld by:** Magic numbers.
- **If broken:** Adding a third tool (for example `aria2c`) would make
  "curl + aria2c" or "wget + aria2c" report the curl/wget message.
- **Status:** **Encoded.** DL4001 uses `data Downloader = Curl | Wget` in a `Set`, and "both used" is `usesBoth`, which tests for both members. That is equivalent to `size >= 2` while there are two tools, and stays correct if one is added.

### I22. Shellcheck rule: `stageOpts` always has an entry for `stageIdx`

- **Invariant:** `addVars`, `setShell` and `shellPragma` update
  `stageOpts ! stageIdx` with `Map.update`. That has no effect if the key is
  missing. Every constructor of `Acc` inserts that key.
- **Where:** `src/Hadolint/Rule/Shellcheck.hs:14-190`.
- **Upheld by:** Every branch inserting `stageIdx` (or `stageIdx + 1`
  together with the new index).
- **If broken:** SHELL or ENV changes are silently lost when a later stage
  inherits from this one.
- **Status:** **Not encoded.** Making "current stage has an entry" structural would mean rewriting the rule's state (for example `current :: ShellOpts` plus a map of finished stages). That is a larger refactor of a rule whose behaviour has many edge cases, for an invariant that each constructor visibly maintains.

### I23. `ParsedShell` and `Command` fields are derived from each other

- **Invariant:**
  - `presentCommands` is computed from `parsed`, which is computed from
    `original`.
  - `Command.flags` is computed from `Command.arguments` (same part ids).
  - `getValueId` returns `maxBound` as a sentinel for "no value".
- **Where:** `src/Hadolint/Shell.hs:38-55,139-158,266-311`.
- **Upheld by:** Only `parseShell` builds these values in the library. The
  constructors are exported, and tests and DL4006 pattern-match on them.
- **If broken:** Rules see commands that do not match the script text.
- **Status:** **Not encoded.** Hiding the constructors would need a smart constructor plus pattern synonyms for the tests and for DL4006, which match on them. That is more API surface than the risk justifies.

### I24. Partial functions guarded by local reasoning

- **Invariant:**
  - `shellBasename = last . Text.splitOn "/"` is safe because `splitOn` with
    a non-empty separator never returns `[]` (`src/Hadolint/Shell.hs:121-122`).
  - `fromJust val` in DL3042 is guarded by `isJust val` in the same guard
    (`src/Hadolint/Rule/DL3042.hs:88-95`).
- **Upheld by:** Local reasoning that the compiler does not check.
- **If broken:** A crash if the guards are edited.
- **Status:** **Encoded.** `shellBasename = Text.takeWhileEnd (/= '/')` is total and gives the same result as `last . splitOn "/"`. In DL3042, `pipNoCacheDirSet` matches on `lookup` instead of using `isJust` and `fromJust`.

### I25. Text-indexing rules assume a minimum length

- **Invariant:**
  - DL3000's `isWindowsAbsolute` calls `Text.index path 0` and
    `Text.index path 1`, so it needs at least 2 characters.
  - DL3021's `endsWithSlash` calls `Text.last` on the target after
    `dropQuotes`, so it needs a non-empty result.
- **Where:** `src/Hadolint/Rule/DL3000.hs:22-25`,
  `src/Hadolint/Rule/DL3021.hs:20-22`.
- **Upheld by:** Nothing. The guards check the wrong thing (see B2 and B3).
- **If broken:** hadolint crashes.
- **Status:** **Not encoded.** The total versions would stop the crashes, which changes behaviour. They are reported as bugs B2 and B3 instead.

### I26. Pragma ignore lists are non-empty

- **Invariant:** `ruleList` uses `sepBy1`, so a parsed pragma always names at
  least one rule. The `Just ignores@(_ : _)` patterns in `Pragma` rely on
  this, and treat `Just []` as "no pragma".
- **Where:** `src/Hadolint/Pragma.hs:22-51`, `:83-84`.
- **Upheld by:** `sepBy1`, and a redundant runtime pattern.
- **If broken:** Nothing serious; an empty pragma is treated as no pragma.
- **Status:** **Not encoded.** The only `NonEmpty` version of `sepBy1` is in parser-combinators, which is not a direct dependency (adding it is not allowed). Building one by hand would change `parseIgnorePragma`'s public type for no gain, since `Just []` is already handled.

### I27. Line numbers are positive

- **Invariant:** Line numbers in failures are at least 1. The tests assert it
  (`hasInvalidLines`). DL3002 and DL3066 use 0 as a "before the first FROM"
  stage key, and pragma maps use `line + 1`.
- **Where:** `src/Hadolint/Rule/DL3066.hs:50-52`,
  `src/Hadolint/Pragma.hs:27,36`, `src/Hadolint/Process.hs:117`.
- **Upheld by:** language-docker's 1-based positions.
- **If broken:** The pragma and stage lookups (I5) give wrong answers.
- **Status:** **Not encoded.** Line numbers come from language-docker as `Int`. A positive-number newtype would have to wrap every value from that dependency.

### I28. Output destinations and formats are paired by position

- **Invariant:** `write` pairs the `n`-th `-o` with the `n`-th format. Extra
  formats go to stdout, extra outputs get TTY, and there is always at least
  one pair.
- **Where:** `src/Hadolint/Formatter.hs:44-60`.
- **Upheld by:** `zipWithDef`, which is total.
- **If broken:** Missing or duplicated reports.
- **Status:** **Not encoded.** `zipWithDef` is already total and handles every combination.

## Suspected bugs

None of these is fixed: fixing them would change hadolint's output. The
encodings below keep each of them behaving exactly as before.

### B1. Only one ShellCheck finding is reported per `RUN` instruction

`Shellcheck.rule` collects the findings of one `RUN` with `Set.fromList`.
`Ord CheckFailure` compares only `line`, and all findings of one `RUN` share a
line. So the set keeps only the last finding (I2).

```Dockerfile
FROM debian:12
RUN cd /tmp && echo $foo && ls `pwd` | grep x
```

This reports only SC2006. SC2164 (`cd` without `|| exit`) and SC2086
(unquoted `$foo`) are dropped, although each is reported when it is alone in a
`RUN`.

### B2. DL3000 crashes on a one-character or empty `WORKDIR`

`isWindowsAbsolute` indexes characters 0 and 1 without checking the length
(I25). DL3045 has a total version of the same function.

```Dockerfile
FROM debian:12
WORKDIR a
```

The same happens with `WORKDIR ""`. Both crash with
`Data.Text...index: Index too large`.

### B3. DL3021 crashes when the `COPY` target is an empty quoted string

`endsWithSlash` checks that the target is non-empty before it drops the
quotes, not after (I25).

```Dockerfile
FROM debian:12
COPY a b ""
```

This crashes with `Data.Text.last: empty input`.

### B4. DL3010 forgets archives extracted in earlier stages

The step function returns `emptyState Empty` on every `FROM`. All failures of
this rule are computed from the final state, so a later `FROM` discards
earlier stages' findings.

```Dockerfile
FROM debian:12 AS a
COPY foo.tar.gz /tmp/
RUN tar -xf foo.tar.gz
FROM debian:12
```

There is no DL3010 here. Without the last line, DL3010 is reported on line 2.

### B5. `# hadolint stage ignore=` misses its own `FROM` and leaks into the next stage's `FROM`

The pragma is stored at the `FROM` line. `stageIgnores` looks for keys
strictly below the failure line (I5). So a failure on that `FROM` line uses
the previous stage's set, and a failure on the next `FROM` line uses this
stage's set.

```Dockerfile
# hadolint stage ignore=DL3006
FROM ubuntu
RUN true
FROM debian
```

DL3006 is reported for `ubuntu` (line 2) and suppressed for `debian`
(line 4). The opposite of both is expected.

### B6. `--ignore` does not replace the config file's ignore list

The help text says "If present, the ignore list in the config file is
ignored". But `applyPartialConfiguration` and the `Semigroup` instance
concatenate the lists. With a config file containing `ignored: [DL3006]`, the
command `hadolint -c cfg --ignore DL3007 Dockerfile` ignores both rules. The
same holds for the formats: `HADOLINT_FORMAT=json hadolint -f gnu Dockerfile`
prints a JSON report and then a GNU report, so `-f` cannot override the
environment.

### B7. Shell completion for `--format` lacks `gnu`

The `completeWith` list in `Commandline.hs` omits `"gnu"`, although the
parser and the help text accept it. Running
`hadolint --bash-completion-index 2 --bash-completion-word hadolint --bash-completion-word -f`
lists every format except `gnu`.

### B8. `Monoid DLSeverity` and `Monoid OutputFormat` break the identity law

Both semigroups are "last wins", and `mempty` is `DLIgnoreC` or `TTY`. So
`x <> mempty == mempty` instead of `x`. Nothing in hadolint uses `mempty` at
these types today, but `mconcat`, `foldMap` or a `Maybe`-free merge would give
surprising results.
