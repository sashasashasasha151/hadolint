# Invariants in hadolint

This file lists properties that the code under `src/` and `app/` depends on
for correctness but that the compiler does not check. Each entry gives where
the property lives, how it is upheld today, and what breaks if it stops
holding.

Line numbers refer to the code as it was before any change was made.
Each entry ends with a **Status** line. It says whether the invariant is now
checked by the compiler and how, or why it was left as it is.

Behaviour is unchanged. To check this, the original and the modified binary
were run on 1,944 Dockerfiles (every Dockerfile snippet from the test-suite,
plus the reproducers below), using every output format and a range of
command-line, environment-variable and config-file settings. The runs also
covered `--help`, `--version`, `--verbose`, shell completion, `-o` output
files, stdin input, bad configuration and the crashing inputs. All 14,795
captured outputs (stdout, stderr without GHC call-stack lines, and exit codes)
are byte-for-byte identical. The test-suite passes unchanged (809 examples,
0 failures).

**Summary.**
- *Encoded* (21): I1, I2, I3, I4, I5, I7, I13, I16, I17 (exhaustiveness),
  I18, I19, I23, I24, I27, I28, I29, I30, I33, I34, I37, I39.
- *Partly encoded* (2): I6 (except the JSON schema) and I8 (except the help
  text and completion).
- *Not encoded* (16): I9, I10, I11, I12, I14, I15, I20, I21, I22, I25, I26,
  I31, I32, I35, I36, I38. In particular, I14, I35 and I36 cannot be encoded
  without fixing a bug, and fixing bugs is out of scope here.

---

## Entry points and configuration

### I1. The list of Dockerfiles passed to `runLint` is non-empty

- **Invariant:** `runLint` calls `NonEmpty.fromList (dockerfiles cmd)`, so
  `dockerfiles` must hold at least one path when `runLint` runs.
- **Where:** `app/Main.hs:48` (`NonEmpty.fromList`), `app/Main.hs:55-60`
  (`execute`).
- **Upheld by:** clause order in `execute`. The `dockerfiles = []` clause
  comes before the clause that calls `runLint`.
- **If broken:** reordering the clauses, or calling `runLint` from somewhere
  else, makes `hadolint` (for example with only `--no-fail`) crash with
  `NonEmpty.fromList: empty list` instead of printing "Please provide a
  Dockerfile".
- **Status:** **Encoded.** `execute` (`app/Main.hs`) now branches on `NonEmpty.nonEmpty (dockerfiles cmd)`, and `runLint` takes the files as a `NonEmpty FilePath` argument. `NonEmpty.fromList` is gone, so `runLint` cannot be called without files.

### I2. `lint` returns one result per input file

- **Invariant:** `lintIO` turns a `NonEmpty` of paths into a list, runs
  `lint`, and converts the result back with `NonEmpty.fromList`. This is safe
  only because `lint` keeps the length of its input.
- **Where:** `src/Hadolint/Lint.hs:28-34`, `src/Hadolint/Lint.hs:43-55`.
- **Upheld by:** `lint` is a list comprehension plus `fmap`, so it keeps
  length. Nothing checks this.
- **If broken:** if `lint` ever filters files out (for example skipping
  unreadable ones), `lintIO` crashes when the list becomes empty. Results
  could also stop lining up with the input files.
- **Status:** **Encoded.** `lint` (`src/Hadolint/Lint.hs`) now has type `Traversable t => Configuration -> t (…) -> t (Result …)`. It is an `fmap` evaluated with `parTraversable rseq`. `lintIO` traverses the `NonEmpty` directly, and the result type keeps the input's shape and length. Existing callers that pass lists still compile.

### I3. Positional construction of `Configuration` and `PartialConfiguration` matches the field order

- **Invariant:** both records have 14 fields and are built by position in
  several places. Many fields share a type: five `Maybe Bool` / `Bool`
  fields (`noFail`, `noColor`, `verbose`, `strictLabels`,
  `disableIgnorePragma`) and five `[RuleCode]` fields (`errorRules`,
  `warningRules`, `infoRules`, `styleRules`, `ignoreRules`). Swapping two of
  them still type-checks.
- **Where:** `src/Hadolint/Config/Configuration.hs:44-60` (`Default
  Configuration`), `:62-79` (`applyPartialConfiguration`), `:150-167`
  (`Semigroup PartialConfiguration`, which matches `a1..a14` against
  `b1..b14`), `:169-185` (`Monoid`);
  `src/Hadolint/Config/Commandline.hs:97-111` (`parseConfiguration`, an
  applicative chain); `src/Hadolint/Config/Environment.hs:18-33`
  (`getConfigFromEnvironment`).
- **Upheld by:** keeping the field order in mind by hand in six places.
- **If broken:** options silently feed the wrong setting. For example
  `HADOLINT_NOFAIL` could set `noColor`, or `--warning DL3000` could make the
  rule an error.
- **Status:** **Encoded.** Every construction of `Configuration`, `PartialConfiguration`, `OverrideConfig` and `CommandlineConfig` now uses named fields: `Default`, `applyPartialConfiguration`, `Semigroup` and `Monoid` in `Configuration.hs`; a `do` block with `RecordWildCards` in `Environment.hs`; and `ApplicativeDo` blocks in `Commandline.hs` for `parseConfiguration` and `parseCommandline`. Each value is bound to a variable named after its field. `StrictData` turns a missing field into a compile error. `ApplicativeDo` desugars to the same `<$>`/`<*>` chain in the same order, so `--help` and completion are unchanged (checked byte for byte).

### I4. Merge precedence of configuration sources

- **Invariant:** when partial configurations are combined
  (`env <> file <> cmdline`), scalar settings are right-biased (the later
  source wins) and list settings are concatenated. For
  `partialFailureThreshold :: Maybe DLSeverity`, right bias comes from
  `Maybe`'s `Semigroup` combined with the last-wins `Semigroup DLSeverity`,
  not from `<|>` as for the other scalars.
- **Where:** `src/Hadolint/Config/Configuration.hs:150-167` (line 167:
  `a14 <> b14`); `src/Hadolint/Rule.hs:59`.
- **Upheld by:** the unusual `_ <> s2 = s2` instance for `DLSeverity`.
- **If broken:** making `DLSeverity`'s `Semigroup` anything else (for
  example "most severe wins", which is a natural choice) changes which
  `failure-threshold` wins, with no compile error.
- **Status:** **Encoded.** `partialFailureThreshold` is now merged with `b <|> a`, like the other single-value settings. The `Semigroup DLSeverity` instance it relied on has been removed (see I5), so nothing can depend on it any more.

### I5. The `Semigroup`/`Monoid` instances of `DLSeverity` and `OutputFormat` break the monoid laws

- **Invariant:** code that uses `mempty`/`<>` on these types expects the
  monoid laws. They do not hold: `x <> mempty == mempty` instead of `x`
  (`mempty` is `DLIgnoreC` and `TTY`).
- **Where:** `src/Hadolint/Rule.hs:59-61`,
  `src/Hadolint/Formatter/Format.hs:55-59`.
- **Upheld by:** nothing. Today only I4 uses the `DLSeverity` instance, and
  only in a way that happens to work. Nothing uses the `OutputFormat`
  instance.
- **If broken:** any generic code (`mconcat`, `foldMap`, `Maybe`'s monoid)
  gives surprising results. For example `mconcat [DLErrorC]` is `DLErrorC`,
  but `DLErrorC <> mempty` is `DLIgnoreC`.
- **Status:** **Encoded.** The `Semigroup`/`Monoid` instances of `DLSeverity` (`Rule.hs`) and `OutputFormat` (`Formatter/Format.hs`) have been removed. Nothing in the library, executable or tests used them except I4. Note that this is a change to the Haskell library API, not to hadolint's behaviour.

### I6. Severity names are defined in several places that must agree

- **Invariant:** the text names of severities must be identical everywhere
  they are parsed or printed, and `pretty` output must parse back.
- **Where:** `src/Hadolint/Rule.hs:41-48` (`readEitherSeverity`), `:50-57`
  (`readMaybeSeverity`, a copy of the same table), `:66-71`
  (`Pretty DLSeverity`); `src/Hadolint/Config/Commandline.hs:267-274`
  (shell completion list); `contrib/hadolint.json` (`failure-threshold`
  enum).
- **Upheld by:** manual copying.
- **If broken:** for example `HADOLINT_FAILURE_THRESHOLD=none` (parsed with
  `readMaybeSeverity`) and `--failure-threshold none` (parsed with
  `readEitherSeverity`) would start to behave differently.
- **Status:** **Encoded** for the Haskell code. `severityName :: DLSeverity -> Text` (`Rule.hs`) is the single, exhaustive table of names. `severityNames` adds the alias `none`, and `readEitherSeverity`, `readMaybeSeverity`, `Pretty DLSeverity` and the `--failure-threshold` completion list are all derived from it (`DLSeverity` now derives `Enum`/`Bounded`). The derived completion list is identical to the old hand-written one. **Not encoded:** `contrib/hadolint.json` is a separate JSON file; keeping it in sync would need code generation or a test.

### I7. Label type names: parser and printer agree

- **Invariant:** `readEitherLabelType` and `Pretty LabelType` use the same
  names (`"hash"` maps to `GitHash`, and so on). `""` is an extra alias for
  `RawText`.
- **Where:** `src/Hadolint/Rule.hs:121-130`, `:142-149`.
- **Upheld by:** manual copying.
- **If broken:** `--verbose` prints a label schema that cannot be written
  back into a config file. A new `LabelType` constructor can be printed but
  never parsed.
- **Status:** **Encoded.** `labelTypeName :: LabelType -> Text` (`Rule.hs`) is the single, exhaustive table. `readEitherLabelType` (plus the `""` alias) and `Pretty LabelType` are derived from it (`LabelType` now derives `Enum`/`Bounded`).

### I8. Output format names: parser, printer, help and completion agree

- **Invariant:** `readMaybeOutputFormat` and `Pretty OutputFormat` must use
  the same names. The `--format` help text and completion list should list
  the same set.
- **Where:** `src/Hadolint/Formatter/Format.hs:43-53`, `:77-88`;
  `src/Hadolint/Config/Commandline.hs:149-166`.
- **Upheld by:** manual copying. The help and completion lists have already
  drifted apart (see bug B6).
- **If broken:** a format that can be printed can't be selected, or the
  reverse.
- **Status:** **Partly encoded.** `outputFormatName :: OutputFormat -> Text` (`Formatter/Format.hs`, exported) is the single table, and `readMaybeOutputFormat` and `Pretty OutputFormat` are derived from it. **Not encoded:** the `--format` help text and completion list. Deriving the completion list would add `gnu` to it, which fixes bug B6 and so changes command-line behaviour. It would also change the listed order.

### I9. The constructor order of `DLSeverity` carries meaning

- **Invariant:** the derived `Ord` must put more severe constructors first
  (`DLErrorC < DLWarningC < DLInfoC < DLStyleC < DLIgnoreC`). The exit-code
  check counts a failure as "at or above the threshold" when
  `severity <= threshold`.
- **Where:** `src/Hadolint/Rule.hs:20-26`; `app/Main.hs:24-28`
  (`noFailure`).
- **Upheld by:** declaration order plus `deriving Ord`.
- **If broken:** reordering the constructors (for example alphabetically)
  inverts `--failure-threshold` and changes exit codes.
- **Status:** **Not encoded.** The ordering *is* the derived `Ord`. An explicit rank function would only restate the same order, and type-level levels would make the code much harder to change. A Haddock comment on `DLSeverity` now states that the order is significant.

### I10. Severity override precedence

- **Invariant:** if a rule appears in several override lists, `error` wins
  over `warning`, `warning` over `info`, and `info` over `style`. Ignoring
  (via `ignoreRules` or `DLIgnoreC`) happens after overriding.
- **Where:** `src/Hadolint/Lint.hs:63-87` (`fixSeverity`).
- **Upheld by:** the composition order
  `makeSeverity DLErrorC . … . makeSeverity DLStyleC`. The innermost call
  runs first and the outermost has the last word.
- **If broken:** reordering the composition changes the reported severities
  and the exit codes.
- **Status:** **Not encoded.** The composition order is the specification, and a type would not express it more clearly. A comment in `fixSeverity` now explains the precedence.

### I11. Command-line flags with a boolean value have no default

- **Invariant:** every boolean flag in `parseConfiguration` must be
  `optional (flag' True …)`, so that "not given" is `Nothing` and does not
  override the environment or the config file.
- **Where:** `src/Hadolint/Config/Commandline.hs:113-142`, `:233-251`. The
  rule is stated in a comment at lines 113-117.
- **Upheld by:** a comment.
- **If broken:** using `switch` instead gives `Just False` when the flag is
  absent, which overrides `no-fail: true` from a config file.
- **Status:** **Not encoded, already mostly type-enforced.** The partial fields are `Maybe Bool`, so `switch` (which gives `Parser Bool`) does not type-check. Only a deliberate `Just <$> switch …` could break the invariant, and the existing comment covers that.

### I12. `contrib/hadolint.json` matches the YAML keys accepted by the parser

- **Invariant:** the JSON schema lists the same keys and values that
  `FromYAML PartialConfiguration`/`OverrideConfig` accept.
- **Where:** `contrib/hadolint.json`;
  `src/Hadolint/Config/Configuration.hs:188-243`.
- **Upheld by:** manual upkeep.
- **If broken:** editors validate config files incorrectly.
- **Status:** **Not encoded.** The schema is an external JSON file. Checking it would need a test or code generation, not a type change.

---

## Rule framework and processing

### I13. A `veryCustomRule` done callback must keep the failures that the step function collected

- **Invariant:** the done callback gets the final `State` (accumulated
  failures plus custom state) and must return *all* failures. That means
  the accumulated ones first, then any new ones.
- **Where:** `src/Hadolint/Rule.hs:203-226`. Callbacks:
  `Rule/DL3002.hs:37-38`, `DL3009.hs:43-52`, `DL3010.hs:36-39`,
  `DL3049.hs:44-46`, `DL3057.hs:48-50`, `DL3060.hs:44-52`,
  `DL3066.hs:40-41`.
- **Upheld by:** convention and the Haddock comment. DL3009 and DL3060
  already throw away `fails` in their `Acc` case. That is only correct
  because their step functions never call `addFail`. DL3010's step function
  also resets the failure list on every `FROM` (`emptyState Empty`) under
  the same assumption.
- **If broken:** adding an `addFail` to the step function of DL3009, DL3060
  or DL3010 makes those failures silently vanish.
- **Status:** **Encoded.** The done callback of `veryCustomRule` now has type `a -> Failures`. It sees only the custom state and returns only the *additional* failures, which `veryCustomRule` appends after the step failures (`fails <> done st`). All seven callbacks were adapted (DL3002, DL3009, DL3010, DL3049, DL3057, DL3060, DL3066), and each returns its failures in the same order as before. **Not encoded:** DL3010's step function still resets its whole `State` on `FROM`, including step failures, but its steps never add any. Changing that is bound up with bug B5.

### I14. `CheckFailure`'s `Ord` compares only the line number

- **Invariant:** `compare` on `CheckFailure` looks only at `line`, while
  `Eq` compares all fields. Report ordering depends on this: results are
  sorted by line with `Seq.unstableSort`. Within a line, the order comes
  from the order in which rules are combined in `Process.failures` and from
  the sort itself.
- **Where:** `src/Hadolint/Rule.hs:87-96`;
  `src/Hadolint/Formatter/Format.hs:97-101` (`toResult`);
  `app/embedded.hs:56`; `src/Hadolint/Rule/Shellcheck.hs:47-51`, which puts
  `CheckFailure`s into a `Set`.
- **Upheld by:** nothing. `Ord` and `Eq` disagree.
- **If broken / consequence:** any `Set CheckFailure` or `Map CheckFailure`
  merges distinct failures on the same line. This already happens; see
  bug B3.
- **Status:** **Not encoded.** Making `Ord` consistent with `Eq` would change the output: the ShellCheck rule would start reporting more than one finding per line (that is fixing bug B3), and the order of failures on the same line would change. Both are forbidden here. The behaviour is documented in this file.

### I15. Parse errors and check results are mutually exclusive in `Result`

- **Invariant:** a `Result` has either exactly one parse error and no
  checks, or no parse errors and any number of checks.
- **Where:** `src/Hadolint/Formatter/Format.hs:91-101` (`Result`,
  `toResult`); `app/embedded.hs:49-56`; `app/Main.hs:24-28`
  (`noFailure` treats any error as failure).
- **Upheld by:** `toResult` is the only producer in the CLI. `embedded.hs`
  has its own copy.
- **If broken:** formatters would print both, and JUnit's
  `failures`/`errors` counts would be wrong.
- **Status:** **Not encoded.** A sum type (`ParseFailed err | Checked failures`) would touch every formatter. The test-suite also builds `Result` values directly (`SonarQubeSpec`), so tests would have to change. With I16 encoded, `toResult` is the only producer in both executables.

### I16. The WASM entry point and the CLI build `Result` the same way

- **Invariant:** `app/embedded.hs` re-implements `Format.toResult`,
  including the `Seq.unstableSort`. The two must stay identical so that the
  online linter reports the same order as `hadolint -f json`.
- **Where:** `app/embedded.hs:49-56`,
  `src/Hadolint/Formatter/Format.hs:97-101`.
- **Upheld by:** manual copying.
- **If broken:** the online linter and the CLI report the same findings in
  different orders.
- **Status:** **Encoded.** `doLint` in `app/embedded.hs` now calls `Format.toResult`. There is a single definition of how results are built and sorted. The module only builds for wasm32; it was type-checked natively against a stub `GHC.Wasm.Prim`.

### I17. Failures that reach a formatter never have severity `DLIgnoreC`

- **Invariant:** `fixSeverity` removes `DLIgnoreC` failures, so formatters
  never see them. Several formatters map severities with a wildcard `_`
  that silently covers `DLIgnoreC` (and any future constructor).
- **Where:** `src/Hadolint/Lint.hs:84-87`;
  `src/Hadolint/Formatter/Format.hs:103-110`;
  `Formatter/TTY.hs:52-59`; `Formatter/Codeclimate.hs:112-119`;
  `Formatter/Sarif.hs:157-163`; `Formatter/SonarQube.hs:100-108`.
- **Upheld by:** the filter in `fixSeverity`. The wildcards hide the case
  from the exhaustiveness checker.
- **If broken:** adding a severity (for example `DLNoteC`) produces an empty
  `"level"` in JSON/Checkstyle/Gnu output with no warning at compile time.
- **Status:** **Encoded (exhaustiveness).** Every severity mapping in the formatters now lists `DLIgnoreC` and the other constructors explicitly instead of using `_` (`Format.severityText`, `TTY.colorizedSeverity`, `Codeclimate.severityText`, `Sarif.toSeverity`, `SonarQube.toSeverity`/`toType`). The library is now compiled with `-Werror=incomplete-patterns` (`hadolint.cabal`), so a new severity constructor is a compile error until every mapping handles it. Before this change the library had no incomplete-pattern warnings. **Not encoded:** that `DLIgnoreC` never *reaches* a formatter. That would need a separate "reportable severity" type flowing through `CheckFailure`/`Result`, which tests construct directly.

### I18. Stage-level ignore lookup relies on a sentinel `0`

- **Invariant:** `stageIgnores` prepends `0` to the list of keys before
  `last`, so `last` never sees an empty list. `0` is never a real key,
  because line numbers start at 1. `IntMap.keys` is ascending, so `last`
  picks the closest key before `line`.
- **Where:** `src/Hadolint/Process.hs:115-120`.
- **Upheld by:** the `0:` sentinel and knowing that lines start at 1.
- **If broken:** removing the sentinel crashes `last` on files whose first
  failure comes before any `FROM`/stage pragma.
- **Status:** **Encoded.** `stageIgnores` now uses `IntMap.lookupLT`, which returns `Maybe` and needs neither `last` nor the `0` sentinel. It keeps the same strict `<` comparison, so bug B4 is unchanged.

### I19. Ignore pragma lists are non-empty

- **Invariant:** `ruleList` uses `sepBy1`, so a successful parse always
  returns at least one rule code. The `Just ignores@(_ : _)` patterns guard
  against an impossible empty list.
- **Where:** `src/Hadolint/Pragma.hs:27,36,49`, `:84-85`.
- **Upheld by:** the parser combinator. The type (`[Text]`) does not show it.
- **If broken:** nothing today. If the parser were relaxed to `sepBy`,
  `# hadolint ignore=` would quietly become a no-op.
- **Status:** **Encoded.** `ruleList` now returns `NonEmpty Text`. It is built as `(:|) <$> ruleName <*> many (separator >> ruleName)`, which is how `sepBy1` is defined, so parsing is unchanged. `parseIgnorePragma` and the other pragma parsers return `Maybe (NonEmpty Text)`, and the dead `(_ : _)` patterns are gone.

### I20. Line pragmas apply to the instruction starting on the next line

- **Invariant:** an ignore pragma on line *n* is stored under *n + 1*. It
  only covers failures whose `line` is exactly *n + 1*, which is the start
  line of the next instruction.
- **Where:** `src/Hadolint/Pragma.hs:27,36`; `src/Hadolint/Process.hs:108-113`.
- **Upheld by:** the language-docker parser assigning start lines.
- **If broken:** a blank or comment line between the pragma and the
  instruction disables the pragma. This is documented behaviour.
- **Status:** **Not encoded.** This is documented behaviour that depends on the line numbers assigned by language-docker. There is nothing type-shaped to encode.

### I21. Every rule module is registered exactly once

- **Invariant:** each `Hadolint.Rule.DLxxxx` module must be listed in
  `hadolint.cabal`, imported and added to the `<>` chain in
  `Process.failures`, and have a spec in the test-suite. The `code` used
  inside a module must be unique and match the module name.
- **Where:** `src/Hadolint/Process.hs:131-205`, `hadolint.cabal`,
  `src/Hadolint/Rule/*.hs`.
- **Upheld by:** convention. All 73 modules match today (checked by grep).
- **If broken:** a rule that exists and is tested in isolation never runs,
  or two rules share a code and get ignored together.
- **Status:** **Not encoded.** Enforcing it would need Template Haskell or code generation to build the rule list from the modules. The existing `-Wunused-imports` already catches a module that is imported but not added to the chain.

### I22. Label-schema rules cover each `LabelType`

- **Invariant:** for each `LabelType` except `RawText` there is exactly one
  rule (DL3052 Url, DL3053 Rfc3339, DL3054 Spdx, DL3055 GitHash, DL3056
  SemVer, DL3058 Email) that filters the schema by that constructor.
- **Where:** `src/Hadolint/Rule.hs:104-149`;
  `src/Hadolint/Rule/DL3052.hs`–`DL3058.hs`; `src/Hadolint/Process.hs:180-188`.
- **Upheld by:** convention.
- **If broken:** a new label type can be configured but is never checked.
- **Status:** **Not encoded.** A total `LabelType -> rule` mapping would have to rebuild the label rules in a different shape, which risks changing the order of same-line failures. The benefit is small for seven constructors.

---

## Shell analysis

### I23. `getAllFlags` uses `Text.tail` only behind guards

- **Invariant:** `Text.tail arg` is only reached when `arg` starts with `-`
  and is not exactly `-`.
- **Where:** `src/Hadolint/Shell.hs:266-273`.
- **Upheld by:** guard order (`arg == "-"` is tested first, then the
  `isPrefixOf` guard).
- **If broken:** reordering the guards crashes on `RUN foo -`.
- **Status:** **Encoded.** `getAllFlags` now uses pattern guards with `Text.stripPrefix "--"` / `Text.stripPrefix "-"`, so no partial function is used. The result is the same: `drop 2 . takeWhile (/= '=')` on a `--` argument equals `takeWhile (/= '=')` on the rest.

### I24. `shellBasename` uses `last` on the result of `Text.splitOn`

- **Invariant:** `Text.splitOn "/"` never returns `[]`.
- **Where:** `src/Hadolint/Shell.hs:122`.
- **Upheld by:** a property of `Data.Text.splitOn` with a non-empty
  separator.
- **If broken:** only if the separator became empty, which `splitOn`
  rejects anyway.
- **Status:** **Encoded.** `shellBasename` is now `Text.takeWhileEnd (/= '/')`. That is total and equal to `last . Text.splitOn "/"` on every input.

### I25. Shell argument ids increase from left to right, and a flag shares the id of its argument

- **Invariant:** `getValueId`, `getFlagArg` and `dropFlagArg` find "the
  value of flag `-u`" as the argument with the smallest `partId` greater
  than the flag's. This relies on ShellCheck token ids growing from left to
  right and on `getAllFlags` reusing the argument's id. `maxBound` stands
  for "no next argument".
- **Where:** `src/Hadolint/Shell.hs:236-243`, `:264-312`.
- **Upheld by:** ShellCheck's parser and the construction in
  `extractAllArgs`/`getAllFlags`.
- **If broken:** flag values are mixed up with package names. That would
  affect DL3008, DL3013, DL3016, DL3018, DL3041, DL3046 and DL3068.
- **Status:** **Not encoded.** The property comes from ShellCheck's id assignment. Modelling argument positions in types would mean rewriting `Hadolint.Shell` and every rule that uses it.

### I26. `ParsedShell`'s derived fields match its `original` text

- **Invariant:** `parsed` and `presentCommands` are computed from
  `original`. Only `parseShell` should build a `ParsedShell`.
- **Where:** `src/Hadolint/Shell.hs:51-55`, `:139-153`. The constructor is
  exported, since the module has no export list. It is pattern-matched
  positionally in `Shell.hs:87,178` and `Rule/DL4006.hs:38`.
- **Upheld by:** convention.
- **If broken:** a hand-built `ParsedShell` makes ShellCheck (which uses
  `original`) and the command-based rules (which use `presentCommands`)
  disagree.
- **Status:** **Not encoded.** Hiding the constructor needs an explicit export list for `Hadolint.Shell`. That list would have about 45 names, all used by rules and tests, and it would add upkeep for every new helper. Record update through the exported fields would still be possible. The cost is higher than the benefit while `parseShell` remains the only producer.

---

## Rule state machines

### I27. ShellCheck rule: `opts` is only read in the `Acc` state

- **Invariant:** `data Acc = Acc {opts, …} | Empty` has partial field
  selectors. `getFailures … s = … (opts s)` is safe only because the
  `Empty` clause comes before it.
- **Where:** `src/Hadolint/Rule/Shellcheck.hs:14-22`, `:44-45`.
- **Upheld by:** clause order.
- **If broken:** reordering the clauses crashes with "No match in record
  selector opts" on any `RUN` before the first `FROM`/`ARG`/`ENV`/`SHELL`.
- **Status:** **Encoded.** `getFailures` now pattern-matches `Acc {opts}`, and the module enables `NoFieldSelectors`, so `opts` can no longer be used as a partial function. Clause order no longer matters, and `-Werror=incomplete-patterns` catches a missing case.

### I28. DL3059: `flags`/`count` are only read once `Empty` has been excluded

- **Invariant:** `data Acc = Acc {flags, count} | Empty`. The guards apply
  `flags (state st)` and `count (state st)` only after the guard
  `state st == Empty`.
- **Where:** `src/Hadolint/Rule/DL3059.hs:9-12`, `:24-32`.
- **Upheld by:** guard order.
- **If broken:** a crash on the first `RUN` of the file.
- **Status:** **Encoded.** The `RUN` step is now a single `case state st of Acc {flags, count} | … -> …; _ -> …`, which is equivalent to the old guards. The module enables `NoFieldSelectors`.

### I29. Other rule states: partial selectors that are only used in patterns

- **Invariant:** the same `Acc {…} | Empty` shape, with partial selectors,
  appears in DL3009, DL3010, DL3022, DL3033, DL3041, DL3042 (`Acc` and
  `Stage`), DL3045 (`Acc` and `Stage`), DL3060 and DL3066. Today the
  selectors are only used for pattern matching and record construction.
  None is applied as a function.
- **Where:** the `data Acc` declaration at the top of each module.
- **Upheld by:** convention.
- **If broken:** a later edit that writes `stageIdx acc` crashes on `Empty`.
- **Status:** **Encoded.** `NoFieldSelectors` is enabled in every module whose state type has several constructors with fields: Shellcheck, DL3009, DL3010, DL3033, DL3041, DL3042, DL3045, DL3059, DL3060 and DL3066. Field names still work in patterns, puns and record construction, but no partial selector function exists. DL3002, DL3049 and DL3057 use positional constructors without fields, so they need nothing. DL3022 has been collapsed (I30).

### I30. DL3022: `Empty` means the same as "zero stages, no names"

- **Invariant:** every function treats `Empty` exactly like
  `Acc {count = 0, names = ∅}`. The two-constructor type is redundant.
- **Where:** `src/Hadolint/Rule/DL3022.hs:8-11`, `:31-49`.
- **Upheld by:** each helper having a matching `Empty` clause.
- **If broken:** a new helper that forgets the `Empty` clause gives a
  different answer before the first `FROM`.
- **Status:** **Encoded.** DL3022's state is now the single-constructor record `Acc {count, names}`, which starts at `Acc 0 ∅`. The redundant `Empty` and its four duplicate clauses are gone.

### I31. DL3033 / DL3041: the env map has an entry for the current stage

- **Invariant:** `envs` always has a key for `stageIdx`. `registerEnvs` uses
  `Map.adjust`, which silently does nothing when the key is missing. The two
  modules carry identical copies of this stage-tracking code.
- **Where:** `src/Hadolint/Rule/DL3033.hs:136-189`,
  `src/Hadolint/Rule/DL3041.hs:168-221`.
- **Upheld by:** `newStage` and the `Empty` cases always insert the key.
- **If broken:** `ENV` lines are lost and versions given via variables are
  reported as unpinned. A fix applied to one copy is easy to forget in the
  other.
- **Status:** **Not encoded.** Making the "current stage has an entry" property total would need a dedicated stage-map type. Merging the two copies would need a new shared module whose small differences (`*` in version characters, flags with values) must be kept exactly. Both are larger refactors than the risk justifies here.

### I32. ShellCheck rule: `stageOpts` has an entry for `stageIdx`

- **Invariant:** `Map.update … stageIdx stageOpts` in `addVars`, `setShell`
  and `shellPragma` assumes the key exists.
- **Where:** `src/Hadolint/Rule/Shellcheck.hs:58-180`.
- **Upheld by:** `newStage` and the `Empty` cases always insert it.
- **If broken:** a later `FROM <stage>` inherits stale shell options.
- **Status:** **Not encoded.** This has the same shape as I31. A dedicated stage-map type is the real fix, and it would be a substantial rewrite of the rule.

### I33. DL3042: `fromJust` is only applied after `isJust`

- **Where:** `src/Hadolint/Rule/DL3042.hs:116-122`.
- **Upheld by:** guard order, plus an earlier `isNothing` guard.
- **If broken:** a crash on `ENV PIP_NO_CACHE_DIR=…`.
- **Status:** **Encoded.** `pipNoCacheDirSet` is now a `case` on `lookup "PIP_NO_CACHE_DIR" pairs`. `fromJust`, `isJust` and `isNothing` are gone, and the result is the same for every input, including `[]`.

### I34. DL4001: integers stand for downloaders

- **Invariant:** in the `IntSet` state, `0` means curl and `1` means wget.
  "Both used" is `size >= 2`.
- **Where:** `src/Hadolint/Rule/DL4001.hs:29-35`.
- **Upheld by:** the single `if w == "curl" then 0 else 1`.
- **If broken:** adding a third tool (say `fetch` as `2`) makes curl+fetch
  report "wget and curl".
- **Status:** **Encoded.** DL4001's state is now `Set Downloader` with `data Downloader = Curl | Wget`, and a total `downloader :: Text -> Maybe Downloader` replaces the `0`/`1` codes.

### I35. DL3000: `isWindowsAbsolute` needs at least two characters

- **Invariant:** `Text.index path 0` and `Text.index path 1` need
  `length path >= 2`. DL3045 has a safe copy of the same function, built
  with `uncons`, and the two are meant to agree.
- **Where:** `src/Hadolint/Rule/DL3000.hs:22-25`,
  `src/Hadolint/Rule/DL3045.hs:83-89`.
- **Upheld by:** nothing. Absolute paths and paths starting with `$` are
  filtered first, but short relative paths are not.
- **If broken:** see bug B1. It is already broken.
- **Status:** **Not encoded.** Any safe version changes the result for `WORKDIR a` from a crash to a report. That would fix bug B1, and behaviour must not change. The copy in DL3045 is already safe.

### I36. DL3021: `Text.last` needs a non-empty argument

- **Invariant:** `endsWithSlash` checks that `t` is non-empty, but then
  calls `Text.last` on `dropQuotes t`, which can be empty.
- **Where:** `src/Hadolint/Rule/DL3021.hs:20-22`.
- **Upheld by:** nothing.
- **If broken:** see bug B2. It is already broken.
- **Status:** **Not encoded.** This is the same situation as I35: a safe version would fix bug B2.

---

## Output

### I37. `filePathInReport` replaces the file name only when it is given

- **Invariant:** four formatters each re-implement
  `if null filePathInReport then fileName else getFilePath filePathInReport`.
  The `getFilePath Nothing = ""` branch is unreachable.
- **Where:** `Formatter/Checkstyle.hs:76-77,104-106`;
  `Formatter/Codeclimate.hs:110,149-154`;
  `Formatter/SonarQube.hs:89,110-115`; `Formatter/JUnit.hs:96`.
- **Upheld by:** each copy putting the `null` check in front.
- **If broken:** if a copy calls `getFilePath` without the check, the
  report contains an empty file name.
- **Status:** **Encoded.** A single `reportFileName :: Text -> Maybe FilePath -> Text` (`maybe fileName Text.pack`) in `Formatter/Format.hs` is now used by Checkstyle, Codeclimate, SonarQube and JUnit. The four local `null`-check copies and the unreachable `getFilePath Nothing` branches are gone.

### I38. `write` always produces at least one output

- **Invariant:** `zipWithDef` returns at least one `(path, format)` pair.
  With no `-o` and no `-f` the default is stdout/TTY.
- **Where:** `src/Hadolint/Formatter.hs:49-68`.
- **Upheld by:** the first clause of `zipWithDef`.
- **If broken:** hadolint prints nothing but still exits with the
  failure code.
- **Status:** **Not encoded.** `zipWithDef` is ten lines long and its first clause makes the property obvious. A `NonEmpty` result would add conversions without removing any real risk.

### I39. Parallel linting keeps input order

- **Invariant:** results are printed in the order the files were given.
- **Where:** `src/Hadolint/Lint.hs:43-55` (`parList rseq`).
- **Upheld by:** `parList` only evaluates elements and never reorders them.
- **If broken:** the output order would become nondeterministic.
- **Status:** **Encoded as a consequence of I2.** `lint` is now an `fmap` over an arbitrary `Traversable`, so parametricity guarantees it can neither reorder nor drop results. The evaluation strategy (`parTraversable rseq`) only forces elements.

---

## Suspected bugs

These were found while collecting the invariants. They are **not fixed**,
because the task requires unchanged behaviour. Every one was reproduced with
the original binary.

### B1. `WORKDIR` with a one-character relative path crashes hadolint (DL3000)

```Dockerfile
FROM alpine:3
WORKDIR a
```

`hadolint` aborts with `Data.Text…index: Index too large` and exit code 1,
and prints no report. `WORKDIR ""` also crashes. The cause is the unchecked
`Text.index path 1` in `Rule/DL3000.hs:24` (I35).

### B2. `COPY` with several sources and an empty quoted target crashes (DL3021)

```Dockerfile
FROM alpine:3
COPY a b ""
```

`hadolint` aborts with `Data.Text.last: empty input`. `t` is checked for
emptiness, but `dropQuotes t` is not (I36).

### B3. Only one ShellCheck finding per `RUN` is reported

```Dockerfile
FROM alpine:3
RUN cd /tmp; echo `ls`
```

ShellCheck reports SC2164 and SC2006, but hadolint prints only SC2006.
`Rule/Shellcheck.hs:47-51` collects the findings in a `Set`, and
`Ord CheckFailure` compares only the line, so all findings from one
instruction count as equal (I14).

### B4. `# hadolint stage ignore=…` is off by one stage at the `FROM` line

```Dockerfile
# hadolint stage ignore=DL3006
FROM ubuntu
RUN echo hi
FROM debian
```

DL3006 *is* reported for `FROM ubuntu` (line 2), the stage the pragma
annotates. It is *not* reported for `FROM debian` (line 4), the next stage.
`stageIgnores` looks for keys `x < line`, but the pragma's key equals the
`FROM` line (`Process.hs:117`).

### B5. DL3010 forgets earlier stages when it reaches a later `FROM`

```Dockerfile
FROM alpine:3 AS one
COPY x.tar /x.tar
RUN tar -xf x.tar
FROM debian:12
RUN true
```

This reports nothing. Without the last two lines, DL3010 is reported on
line 2. The `From` step resets the whole state, including the archives
already known to be extracted (`Rule/DL3010.hs:28`).

### B6. Shell completion for `--format` is missing `gnu`

`Config/Commandline.hs:155-165` lists every format except `gnu`, although
`gnu` is accepted and appears in the help text (I8).

### B7. The `--ignore` help text does not describe what happens

The help says "If present, the ignore list in the config file is ignored".
In fact the lists are concatenated (`applyPartialConfiguration`). With
`ignored: [DL3006]` in `.hadolint.yaml` and `--ignore DL3007`, both rules
are ignored.

### B8. DL3009's `dockerClean` flag is written but never read

`rememberDockerClean` sets `dockerClean = False` when a `RUN` removes
`/etc/apt/apt.conf.d/docker-clean`, but no code reads the field
(`Rule/DL3009.hs:11,33-35,71-73`). Whatever behaviour was intended is not
implemented.

### B9. `--verbose` prints rule codes in quotes

`Pretty RuleCode` is `pretty (show rc)`, and `Show RuleCode` adds quotes,
so `--verbose --error DL3007` prints `- "DL3007"`
(`Rule.hs:81-85`). This is cosmetic.
