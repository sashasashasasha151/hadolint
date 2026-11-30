# Invariants in hadolint

This file lists properties the code relies on for correctness but that the
compiler does not check. Paths are relative to the repository root. Line
numbers refer to the code before the changes in step 2.

Each entry gives the invariant, where it lives, how it is upheld today, and
what breaks if it is violated. Each entry's **Status** says whether the
compiler now enforces it, and how, or why it was left alone.

Summary: 18 encoded (15 fully, 3 partly), 12 not encoded.

How behaviour was checked to be unchanged:

- The test suite passes (809 examples, 0 failures, before and after), and
  no test file was changed.
- The forced full build shows the same 6 warnings before and after, all
  pre-existing name shadowing in DL3066.
- The original and the new `hadolint` binaries were compared on 1,737
  Dockerfiles. These were every Dockerfile literal in `test/` plus
  hand-written cases for pragmas, multi-stage builds, labels, SHELL, and the
  crashes in B1 and B2. Each file was run alone (TTY and JSON, with exit
  codes), and in batches under 29 option sets: every output format,
  severity overrides, every threshold, `--no-fail`, trusted registries,
  label schemas and strict labels, `--disable-ignore-pragma`, a config
  file, `--file-path-in-report`, multiple formats, and `--verbose`. They
  were also run under 16 environment-variable configurations, and with
  `--help`, `--version`, no arguments, invalid arguments, a bad or missing
  config file, stdin, `-o` output files, and bash completion. Stdout,
  stderr and exit codes were byte-identical, with only the JUnit timestamp
  masked.

---

## Program entry and pipeline

### I1. `runLint` is only called with at least one Dockerfile

- **Invariant:** `runLint` turns `dockerfiles cmd` into a `NonEmpty` with
  `NonEmpty.fromList`. This is safe only if the list is non-empty.
- **Where:** `app/Main.hs:48` (`NonEmpty.fromList $ dockerfiles cmd`),
  `app/Main.hs:56-62` (`execute`).
- **Upheld by:** clause order. The `execute CommandlineConfig {dockerfiles = []}`
  clause comes before the general `execute cmd config = runLint cmd config`
  clause.
- **If broken:** reorder the clauses, or call `runLint` from anywhere else,
  and hadolint crashes with `NonEmpty.fromList: empty list` instead of
  printing "Please provide a Dockerfile".
- **Status:** **Encoded.** `runLint` (`app/Main.hs`) now takes a `NonEmpty FilePath`. `execute` gets it from `NonEmpty.nonEmpty (dockerfiles cmd)`, and the `Nothing` case prints "Please provide a Dockerfile". `NonEmpty.fromList` is gone from `Main`, and no clause order can lead to the crash.

### I2. `lint` returns exactly one result per input file

- **Invariant:** `lintIO` rebuilds a `NonEmpty` from `lint`'s list result with
  `NonEmpty.fromList`. That is safe only because `lint` maps one-to-one over
  its input.
- **Where:** `src/Hadolint/Lint.hs:30-34` (`lintIO`), `src/Hadolint/Lint.hs:44-57` (`lint`).
- **Upheld by:** the body of `lint` (a list comprehension plus `fmap`), which
  happens to preserve length. `lintIO` itself also converts to a list before
  parsing.
- **If broken:** filtering inside `lint` (for example, dropping files that
  fail to parse) could produce an empty list and a runtime crash.
  Reordering would attach results to the wrong files.
- **Status:** **Encoded.** `lint` (`src/Hadolint/Lint.hs`) has the type `Traversable t => Configuration -> t (Text, Either Error Dockerfile) -> t Result`, so its result has the same shape as its input, which the type guarantees. `lintIO` traverses the `NonEmpty` directly, with no `NonEmpty.fromList`. Parallel evaluation uses `parTraversable rseq`, which is what `parList rseq` is defined as. Existing callers that pass a list are unaffected.

### I3. Severity order is the declaration order of `DLSeverity`

- **Invariant:** `--failure-threshold` compares severities with the derived
  `Ord`: `severity f <= cutoff`. So "more severe" means "declared earlier":
  `DLErrorC < DLWarningC < DLInfoC < DLStyleC < DLIgnoreC`.
- **Where:** `src/Hadolint/Rule.hs:20-26` (declaration, `deriving Ord`),
  `app/Main.hs:28` (`noFailure`).
- **Upheld by:** convention. Nothing says the constructor order matters.
- **If broken:** reorder or insert a constructor (for example, sort them
  alphabetically) and the exit-code semantics of `-t` change silently.
- **Status:** **Encoded.** `DLSeverity` no longer derives `Ord`. `src/Hadolint/Rule.hs` defines a total `severityRank :: DLSeverity -> Int`, and `instance Ord DLSeverity` compares ranks. Reordering the constructors no longer changes the threshold. A new constructor triggers an incomplete-pattern warning in `severityRank` until it is given a rank.

### I4. Severity names: parsing and printing agree

- **Invariant:** every `DLSeverity` has one canonical name, and the printers
  and parsers must agree on it. `pretty` must round-trip through
  `readEitherSeverity` and `readMaybeSeverity`. Those two functions must
  accept the same strings (including the alias `none` for `DLIgnoreC`). The
  CLI completion list must match.
- **Where:** `src/Hadolint/Rule.hs:41-48` (`readEitherSeverity`),
  `src/Hadolint/Rule.hs:50-57` (`readMaybeSeverity`, a hand-written copy),
  `src/Hadolint/Rule.hs:66-71` (`Pretty`), `src/Hadolint/Rule.hs:28-39`
  (YAML via `readEitherSeverity`),
  `src/Hadolint/Config/Commandline.hs:258-275` (help text and `completeWith`).
- **Upheld by:** four hand-maintained tables.
- **If broken:** a severity accepted on the command line (`readEitherSeverity`)
  may be rejected in `HADOLINT_FAILURE_THRESHOLD` (`readMaybeSeverity`), or the
  reverse. Also, `--verbose` could print a configuration that cannot be read
  back.
- **Status:** **Encoded.** A single total function `severityName :: DLSeverity -> Text` now holds the names. `Pretty` is defined from it. `severityNames` (all constructors via `Enum`/`Bounded`, plus the alias `none`) is the only parse table. `readEitherSeverity` looks names up there, and `readMaybeSeverity` is defined from `readEitherSeverity`. The `--failure-threshold` completion list is `map fst severityNames`, which gives the same six strings in the same order as before. The help text is still a hand-written string.

### I5. Output format names: parsing and printing agree

- **Invariant:** `pretty` and `readMaybeOutputFormat` are mutual inverses
  over every `OutputFormat`. The `--format` help text and completion list
  name the same formats.
- **Where:** `src/Hadolint/Formatter/Format.hs:43-53` (`Pretty`),
  `src/Hadolint/Formatter/Format.hs:77-88` (`readMaybeOutputFormat`),
  `src/Hadolint/Config/Commandline.hs:142-166` (help and `completeWith`).
- **Upheld by:** hand-maintained parallel tables.
- **If broken:** a new format could be printable but not selectable, or the
  reverse. The completion list has already drifted (see B7).
- **Status:** **Encoded** (except the completion list). A total `outputFormatName :: OutputFormat -> Text` in `src/Hadolint/Formatter/Format.hs` drives `Pretty`. `readMaybeOutputFormat` inverts it over `[minBound .. maxBound]` (`Enum`/`Bounded` are now derived). The `--format` completion list stays hand-written on purpose: deriving it would add the missing `gnu` (B7) and change behaviour. A comment there points to B7.

### I6. Label type names: parsing and printing agree

- **Invariant:** `pretty` and `readEitherLabelType` agree for every
  `LabelType`. `""` is an extra alias for `RawText`.
- **Where:** `src/Hadolint/Rule.hs:121-130`, `src/Hadolint/Rule.hs:142-149`.
- **Upheld by:** hand-maintained parallel tables.
- **If broken:** a label schema printed by `--verbose` could not be read
  back, or a new type could never be selected.
- **Status:** **Encoded.** A total `labelTypeName :: LabelType -> Text` drives `Pretty LabelType`. `readEitherLabelType` inverts it over all constructors, with `""` kept as the explicit alias for `RawText`. The error message is unchanged.

### I7. `Configuration` and `PartialConfiguration` are built positionally in one fixed field order

- **Invariant:** both records have 14 fields, and they are built by position
  in six places, which must all use the declaration order. Many neighbouring
  fields share a type. In `PartialConfiguration` the first three are
  `Maybe Bool`, then five are `[RuleCode]`, then two more are `Maybe Bool`.
  A swap therefore still type-checks.
- **Where:** `src/Hadolint/Config/Configuration.hs:44-60` (`Default`),
  `:62-78` (`applyPartialConfiguration`), `:150-167` (`Semigroup`), `:169-185`
  (`Monoid`); `src/Hadolint/Config/Commandline.hs:97-111`
  (`parseConfiguration`); `src/Hadolint/Config/Environment.hs:18-33`
  (`getConfigFromEnvironment`).
- **Upheld by:** care and code review.
- **If broken:** for example, `--no-fail` could set `noColor`, or
  `HADOLINT_OVERRIDE_INFO` could fill `warningRules`, with no compiler
  error.
- **Status:** **Encoded.** All six construction sites now use field names. `Default Configuration`, `applyPartialConfiguration`, and `Semigroup`/`Monoid PartialConfiguration` use record syntax. `parseConfiguration` (`Commandline.hs`) binds each parser to its field with `ApplicativeDo` and builds the record with `PartialConfiguration {..}`. The statements are independent, so GHC still desugars them to one `<$>`/`<*>` chain in the same order, and `--help` is byte-identical. `getConfigFromEnvironment` does the same in `IO`. All fields are strict (`StrictData`), so a missing field is a compile error and a swapped field is a type or name error.

### I8. Merging partial configurations: last source wins for scalars

- **Invariant:** sources are merged as environment, then config file, then
  command line. For `Maybe` fields the right-hand (later) value wins; list
  and set fields are concatenated. For `partialFailureThreshold` this
  happens only because the code uses `a14 <> b14` on `Maybe DLSeverity`,
  and `instance Semigroup DLSeverity` is "keep the right one".
- **Where:** `src/Hadolint/Config/Configuration.hs:150-167`,
  `src/Hadolint/Rule.hs:59-61`, `app/Main.hs:73-77`.
- **Upheld by:** an unrelated instance on `DLSeverity`.
- **If broken:** if someone gives `DLSeverity` a "max" or "min" semigroup
  (it has an order, after all), the threshold silently stops following
  the precedence rule.
- **Status:** **Encoded.** The `Semigroup PartialConfiguration` instance is now written with two helpers. `later field = field b <|> field a` handles every `Maybe` field, including `partialFailureThreshold`, which no longer goes through `Semigroup DLSeverity`. `both field = field a <> field b` handles the lists, sets and maps. The precedence rule is stated once and no longer depends on an unrelated instance. The results are identical, because `Just x <> Just y = Just y` under the old instance.

### I9. Boolean command-line flags have no default value

- **Invariant:** each optional boolean flag must parse to `Nothing` when
  absent. Otherwise the command line would override the environment and the
  config file with `False`.
- **Where:** `src/Hadolint/Config/Commandline.hs:114-140, 222-238` (the
  comment and the five `optional (flag' True ...)` parsers).
- **Upheld by:** a comment, plus the `Maybe Bool` field type.
- **If broken:** for example, `HADOLINT_NOFAIL=1` would stop working.
- **Status:** **Not encoded.** The `Maybe Bool` field types (now attached to named fields, see I7) already rule out using `switch` directly. The remaining hazard, writing `Just <$> switch`, would need a dedicated parser type and seemed not worth the extra code.

## Results and formatting

### I10. `CheckFailure` is ordered by line only

- **Invariant:** `instance Ord CheckFailure` compares only `line`, while
  `Eq` is derived over all fields. Two code paths rely on this:
  `Format.toResult` sorts failures by line with `Seq.unstableSort`, and the
  Shellcheck rule puts the failures for one `RUN` into a `Set`.
- **Where:** `src/Hadolint/Rule.hs:86-96`,
  `src/Hadolint/Formatter/Format.hs:97-101`,
  `src/Hadolint/Rule/Shellcheck.hs:48-52`.
- **Upheld by:** a hand-written instance.
- **If broken:** with a lawful `Ord`, output order changes and ShellCheck
  results are no longer collapsed. The current behaviour is itself a bug
  (see B3).
- **Status:** **Not encoded.** Making `Ord CheckFailure` lawful, or sorting with an explicit key that includes more fields, would change the output order and fix B3, so it would change behaviour. The instance is left exactly as it is.

### I11. A `Result` holds either a parse error or the sorted checks, never both

- **Invariant:** a `Result` holds either one parse error and no checks, or
  no errors and the failures sorted by line. Only `Format.toResult` builds
  results with this guarantee. `app/embedded.hs` re-implements the same
  construction, sort included, and the two copies must stay identical
  (the embedded build promises "the same document `hadolint -f json`
  writes").
- **Where:** `src/Hadolint/Formatter/Format.hs:91-101`, `app/embedded.hs:49-56`.
- **Upheld by:** a single constructor function, and copy-paste in
  `embedded.hs`.
- **If broken:** the web or WASM linter's report would diverge from the
  command line in order or content.
- **Status:** **Partly encoded.** `app/embedded.hs` now builds its result with `Format.toResult` instead of a hand-made copy, so the WASM report and `hadolint -f json` cannot drift apart. That target builds only for wasm32; the new `doLint` was typechecked and run natively in a scratch module. `Result` itself is unchanged. It is public API, the tests build it directly (`Result "<string>" mempty ...`), and every formatter already handles the general shape. Turning it into an `Either` would touch all ten formatters and the tests, for little gain.

### I12. The parse-error pseudo-rule is called `DL1000` in every formatter

- **Invariant:** all formatters report a parse error under the same code.
- **Where:** `src/Hadolint/Formatter/Codacy.hs:33`, `Codeclimate.hs:83`,
  `Json.hs:46`, `JUnit.hs:108`, `Sarif.hs:79`, `SonarQube.hs:58`.
- **Upheld by:** six separate string literals.
- **If broken:** a typo in one formatter would make parse errors
  unsuppressible or uncorrelatable in that format.
- **Status:** **Encoded.** `parseErrorCode :: RuleCode` in `src/Hadolint/Formatter/Format.hs` is now the only definition of `DL1000`. Codacy, Codeclimate, Json, JUnit, Sarif and SonarQube use `unRuleCode parseErrorCode`.

### I13. Formatters never see `DLIgnoreC`, and each severity mapping covers every severity

- **Invariant:** `Lint.fixSeverity` removes every failure with severity
  `DLIgnoreC` before formatting. Several formatter mappings fall back on a
  wildcard (`_ -> ""`, `_ -> "note"`, `_ -> "INFO"`, ...), so a newly added
  severity would get the wildcard's output and the compiler would not flag it.
- **Where:** `src/Hadolint/Lint.hs:66-88`,
  `src/Hadolint/Formatter/Format.hs:103-110`, `TTY.hs:49-56`,
  `Codeclimate.hs:104-111`, `Sarif.hs:160-163`, `SonarQube.hs:98-106`, and
  `src/Hadolint/Rule/Shellcheck.hs:210-216` (ShellCheck's severity to ours).
- **Upheld by:** call order (filter before format) and wildcard patterns.
- **If broken:** a new severity would print as an empty level or be filed
  under the wrong category, with no exhaustiveness warning.
- **Status:** **Encoded.** Every severity mapping now lists every constructor instead of `_`: `Format.severityText`, `TTY.colorizedSeverity`, `Codeclimate.severityText`, `Sarif.toSeverity`, `SonarQube.toType`/`toSeverity`, and `Shellcheck.getDLSeverity`, which now names ShellCheck's `ErrorC`. Adding a severity now triggers `-Wincomplete-patterns` (part of `-Wall`) in each of them. The "filtered before formatting" half is still upheld only by call order. It is noted in a comment on `DLIgnoreC` in `severityText`.

### I14. The TTY formatter's Bool means "no colour"

- **Invariant:** `Formatter.hWrite` passes `nocolor` into the parameter
  `TTY.hWrite` calls `color`, and `formatCheck` reads it as `nocolor`.
- **Where:** `src/Hadolint/Formatter.hs:42`, `src/Hadolint/Formatter/TTY.hs:23-47`.
- **Upheld by:** the misleading name happens to be passed straight through
  without being negated.
- **If broken:** "fixing" the parameter by negating it would invert the
  colour behaviour.
- **Status:** **Not encoded.** A `ColorMode` type would change the exported `write` and `formatCheck`, which the tests call with a `Bool`. The misleading parameter name in `TTY.hWrite` was renamed from `color` to `nocolor`; that change is not enforced by the type system.

## Rules and ignore handling

### I15. Every rule module is registered exactly once, in a fixed order

- **Invariant:** a rule only runs if it is imported and added to the
  `failures` chain in `Process`, and its module is listed in `hadolint.cabal`.
  The order of the `<>` chain also matters for output. `toResult` uses an
  *unstable* sort, so the order of failures on the same line depends on
  the order in which they were produced (B3's example shows `DL3003` and
  `SC2164` in different orders on different lines).
- **Where:** `src/Hadolint/Process.hs:138-212`, `hadolint.cabal:33-122`.
- **Upheld by:** manual lists.
- **If broken:** a new rule could be silently inactive, or the output order
  could change.
- **Status:** **Not encoded.** Discovering rules automatically would need Template Haskell or a code generator, and the registration order affects output, so it must stay explicit. A module missing from `hadolint.cabal` already makes the build fail.

### I16. Each rule's code is unique and matches its module name

- **Invariant:** `Hadolint.Rule.DLxxxx` sets `code = "DLxxxx"`, and no two
  rules share a code. Pragmas and `--ignore` refer to rules by this code.
- **Where:** every `src/Hadolint/Rule/DL*.hs` (`code = ...` in `where`).
- **Upheld by:** convention.
- **If broken:** ignoring one rule could ignore another, and the
  documentation links would point to the wrong rule.
- **Status:** **Not encoded.** Linking each module to its code would need type-level strings or generated code. That is too heavy for a property that is easy to review.

### I17. Rule codes are not validated

- **Invariant:** `RuleCode` is a bare `Text` newtype, built through
  `IsString` or `coerce` from any string in the config file, environment,
  CLI or pragmas. Code relies only on equality, so unknown codes are
  harmless no-ops.
- **Where:** `src/Hadolint/Rule.hs:74-84`, `Config/Configuration.hs:209,222-225`,
  `Config/Environment.hs:75-79`, `Pragma.hs:86-89`.
- **Upheld by:** design, which is permissive on purpose.
- **If broken:** not applicable. Rejecting unknown codes would be a
  behaviour change. Note that `HADOLINT_IGNORE=` produces the code `""`.
- **Status:** **Not encoded.** Unknown rule codes are accepted on purpose, and validating them would change behaviour.

### I18. The stage-ignore lookup list is never empty

- **Invariant:** `stageIgnores` takes `last` of `0 : [keys < line]`, which
  is non-empty because of the `0 :` prefix. It finds the right stage only
  because real keys are FROM lines (at least 1) or comment lines + 1 (at
  least 2), so the key `0` is never present.
- **Where:** `src/Hadolint/Process.hs:115-121`, `src/Hadolint/Pragma.hs:32-42`.
- **Upheld by:** the `0 :` prefix and 1-based line numbers.
- **If broken:** removing the prefix makes `last` crash on a failure that
  comes before the first FROM.
- **Status:** **Encoded.** `stageIgnores` (`src/Hadolint/Process.hs`) builds the candidate list as `0 :| [...]` and takes `NonEmpty.last`. This has the same semantics as before, but the list is non-empty by type. The "no key 0" assumption is not encoded. It depends on line numbers from `language-docker`.

### I19. An ignore pragma applies to the next line, and its rule list is non-empty

- **Invariant:** `# hadolint ignore=` is stored under `comment line + 1`, so
  it covers the instruction that starts on the following line. The rule list
  is non-empty because of `sepBy1`, and the folds re-check this with
  `Just ignores@(_ : _)`.
- **Where:** `src/Hadolint/Pragma.hs:22-50, 84`.
- **Upheld by:** the parser (`sepBy1`) and a redundant pattern.
- **If broken:** not applicable; this documents behaviour.
- **Status:** **Not encoded.** The parsers could return `NonEmpty`, but `parseIgnorePragma` is exported, and the redundant `(_ : _)` check costs nothing.

### I20. Severity override precedence: error > warning > info > style, then ignore filtering

- **Invariant:** if a code appears in several override lists, the most
  severe wins, because `correctSeverity` applies `style` first and `error`
  last. The ignore filter runs after the overrides.
- **Where:** `src/Hadolint/Lint.hs:66-88`.
- **Upheld by:** the order of function composition.
- **If broken:** reordering the composition changes which override wins.
- **Status:** **Not encoded.** The precedence is a single, short composition, and it is now documented here. Encoding it in types would not make it clearer.

### I21. Shellcheck rule state: shell options exist only after the first relevant instruction

- **Invariant:** in `Rule.Shellcheck`, `Acc` has the fields `opts`,
  `defaultOpts`, `stageIdx`, `stageOpts` and `stages`, and they exist only in
  the non-`Empty` state. `getFailures` uses the partial selector `opts s`,
  which is safe only because its `Empty` clause comes first. `stageOpts`
  must contain `stageIdx`, otherwise `Map.update` silently does nothing.
- **Where:** `src/Hadolint/Rule/Shellcheck.hs:14-22, 44-46, 128, 158, 188`.
- **Upheld by:** clause order, and building every non-`Empty` state with the
  current index present.
- **If broken:** reordering the `getFailures` clauses means hadolint crashes
  with "No match in record selector opts" on the first `RUN` before any
  FROM, ARG, ENV, SHELL or shell pragma.
- **Status:** **Encoded** (except the `stageOpts` part). `Rule.Shellcheck.Acc` is now a single-constructor record, and the rule's state is `Maybe Acc`. `Nothing` is "no shell settings yet". `newStage`, `addVars`, `setShell` and `shellPragma` take `Maybe Acc` and return `Acc`. `getFailures` uses `maybe Shell.defaultShellOpts opts`, so there is no partial selector and no clause-order dependency. The "`stageOpts` contains `stageIdx`" part is not encoded. It would need a map type with a guaranteed key, which is not worth the cost for one module.

### I22. DL3059: `flags` and `count` are only read after the `Empty` check

- **Invariant:** `check` reads `flags (state st)` and `count (state st)`.
  Those selectors are partial and fail on `Empty`. They are safe only
  because the guard `state st == Empty` is tested first.
- **Where:** `src/Hadolint/Rule/DL3059.hs:9-12, 25-33`.
- **Upheld by:** guard order.
- **If broken:** a crash on the first `RUN` of a stage.
- **Status:** **Encoded.** In DL3059, `Acc` is now a single-constructor record, and the state is `Maybe Acc`. `check` pattern-matches on `state st` (`Nothing` or `Just previous`), and `flags` and `count` are read only from `previous`. The partial selectors and the guard-order dependency are gone.

### I23. Rule accumulators with `Acc {..} | Empty` where `Empty` is just "nothing seen yet"

- **Invariant:** in DL3009, DL3010, DL3022, DL3060 and DL3066, the
  accumulator is a sum type with an `Empty` constructor and a record
  constructor, so its fields are partial selectors. Every function must
  handle `Empty` separately, and in each case it does what the record
  version does on an empty record (`emptyImage`/`scratch`, no archives, zero
  stages, stage line 0). The two code paths must stay equivalent.
- **Where:** `src/Hadolint/Rule/DL3009.hs:10-17, 46-55, 57-66`;
  `DL3010.hs:13-18, 41-47, 99-142`; `DL3022.hs:9-12, 34-48`;
  `DL3060.hs:10-16, 42-56`; `DL3066.hs:11-17, 35-70`.
- **Upheld by:** duplicated clauses.
- **If broken:** an edit to the `Acc` clause that is not mirrored in the
  `Empty` clause changes behaviour only for files before the first FROM. A
  partial selector used outside a pattern would crash on `Empty`.
- **Status:** **Encoded.** In all five rules, `Empty` was checked to be behaviourally identical to a specific initial record, so the `Empty` constructor was removed and the rule starts from that record. DL3009 starts from `emptyAcc = Acc emptyImage True mempty mempty`, DL3010 from `emptyAcc = Acc Set.empty Set.empty` (also restored at each FROM), DL3022 from `Acc {count = 0, names = Set.empty}`, DL3060 from `Acc scratch mempty mempty`, and DL3066 from `Acc 0 Map.empty Set.empty`. The duplicated `Empty` clauses are deleted, and the record fields are total. In DL3009 and DL3060, `markFailures` now returns `fails <> ...`. Before, the `Acc` branch discarded `fails`, which is always empty in these rules, so the output is the same.

### I24. Stage-tracking accumulators keep an entry for the current stage

- **Invariant:** in DL3033 and DL3041, `envs` must contain the key
  `stageIdx`, because `Map.adjust` silently does nothing otherwise. Their
  `Acc | Empty` has partial fields, and here `Empty` is *not* the same as an
  empty `Acc` (stage numbering starts at 1 versus 0). DL3042 and DL3045
  (`Stage {stage} | None` and `Acc {..} | Empty`) are similar. DL3033 and
  DL3041 are near-copies of each other that differ on purpose (`*` is
  allowed in DL3041 versions).
- **Where:** `src/Hadolint/Rule/DL3033.hs:13-20, 113-181`,
  `DL3041.hs:12-20, 145-213`, `DL3042.hs:17-25`, `DL3045.hs:16-24`.
- **Upheld by:** every constructor path inserts the current stage.
- **If broken:** an `ENV` declared in a stage is silently not counted.
- **Status:** **Not encoded.** In these rules `Empty` is *not* equivalent to an empty record (different stage numbering), so removing it would need a careful redesign of the stage tracking. The partial fields are only ever accessed by pattern matching. A non-empty-map type for `envs` would add code without making the rules clearer.

### I25. In a `Command`, flags are derived from arguments and share their part ids

- **Invariant:** `flags` must equal `getAllFlags arguments`, with every flag
  carrying the `partId` of the argument it came from. `getArgsNoFlags`,
  `dropFlagArg`, `getFlagArg` and `getValueId` all rely on this. `getValueId`
  returns `maxBound` as a sentinel for "no following argument".
  `dropFlagArg` removes arguments but keeps `flags` unchanged, so after it
  runs the flags may refer to ids that no longer exist.
- **Where:** `src/Hadolint/Shell.hs:42-53, 147-155, 266-319`.
- **Upheld by:** `parseShell` being the only producer in production code.
  The tests build inconsistent `Command`s directly
  (`test/Hadolint/ShellSpec.hs`).
- **If broken:** flag values would be mistaken for packages, or the
  reverse, in every "pin versions" rule.
- **Status:** **Partly encoded.** `getValueId` now returns `Maybe Int` (`Nothing` = no following part) instead of the `maxBound` sentinel. `dropFlagArg` and `getFlagArg` skip the `Nothing` case. This behaves the same as before, because no command part has id `maxBound`. The flags-derived-from-arguments relation is not encoded. A smart constructor for `Command` would break the tests, which build `Command`s whose flags have no matching argument (`test/Hadolint/ShellSpec.hs`).

### I26. DL4001 encodes curl and wget as 0 and 1

- **Invariant:** `extractCommands` maps `curl` to `0` and `wget` to `1` in an
  `IntSet`. The rule fires when the set has size at least 2, meaning "both
  seen".
- **Where:** `src/Hadolint/Rule/DL4001.hs:20-36`.
- **Upheld by:** the magic numbers.
- **If broken:** adding a third tool (for example `fetch`) would make
  "two different tools" ambiguous.
- **Status:** **Encoded.** DL4001 now uses `data Downloader = Curl | Wget` and a `Set Downloader` instead of the 0/1 `IntSet`. The rule ("new tools seen and at least 2 distinct") is unchanged.

### I27. Label types map one-to-one to label-format rules

- **Invariant:** each `LabelType` except `RawText` has exactly one rule that
  checks it (`Url` DL3052, `Rfc3339` DL3053, `Spdx` DL3054, `GitHash` DL3055,
  `SemVer` DL3056, `Email` DL3058). Each rule selects its labels with
  `Map.filter (== T)`.
- **Where:** `src/Hadolint/Rule.hs:107-115`, `src/Hadolint/Rule/DL305[2-8].hs`,
  `src/Hadolint/Process.hs:186-195`.
- **Upheld by:** convention.
- **If broken:** a new label type would be accepted in the config but never
  checked.
- **Status:** **Not encoded.** A total `LabelType -> rule` function would change how the label rules are composed in `Process`, and so the order of failures (see I15). `labelTypeName` (I6) now at least makes every `LabelType` total in one place.

### I28. Non-POSIX shell detection must agree between ShellCheck and DL4006

- **Invariant:** "this SHELL is not POSIX" is decided in two places from the
  same `nonPosixShells` list. `Shell.shellcheck` uses `isInfixOf` on the
  shell name, while DL4006 uses `isPrefixOf` on the SHELL text.
- **Where:** `src/Hadolint/Shell.hs:88, 113-114`, `src/Hadolint/Rule/DL4006.hs:38-39`.
- **Upheld by:** a shared list, but different matching.
- **If broken:** it already is (see B4).
- **Status:** **Not encoded.** Unifying the two checks would fix B4 and change DL4006's output.

### I29. Text indexing is used only on text known to be long enough

- **Invariant:** `Text.tail`, `Text.index`, `Text.last` and `last` must only
  be applied to text or lists that are long enough.
  `Shell.getAllFlags` (`Text.tail` after an `isPrefixOf "-"` guard) and
  `Shell.shellBasename` (`last` on `splitOn`, which is never empty) uphold
  this. DL3000 (`Text.index path 0/1`) and DL3021 (`Text.last` after
  `dropQuotes`) do not.
- **Where:** `src/Hadolint/Shell.hs:122, 272`,
  `src/Hadolint/Rule/DL3000.hs:22-26`, `src/Hadolint/Rule/DL3021.hs:20-22`.
- **Upheld by:** local guards, where they exist.
- **If broken:** hadolint crashes (see B1 and B2).
- **Status:** **Partly encoded.** `Shell.getAllFlags` now uses `Text.stripPrefix "-"` instead of an `isPrefixOf` guard followed by `Text.tail`, and `Shell.shellBasename` uses `Text.takeWhileEnd (/= '/')` instead of `last . Text.splitOn "/"`. Both give the same results and no longer contain partial calls. DL3000 and DL3021 are left unchanged, because making them total would change behaviour (B1, B2).

### I30. Reported line numbers are at least 1

- **Invariant:** every `CheckFailure` carries the 1-based line of a real
  instruction. The test helpers assert this (`hasInvalidLines`).
- **Where:** `src/Hadolint/Rule.hs:86-92`, and every rule.
- **Upheld by:** rules take `line` from `InstructionPos`, never from
  accumulator keys (DL3066 uses key `0` for "before FROM" but reports the
  USER line).
- **If broken:** formatters would emit line 0, which Code Climate and SARIF
  reject.
- **Status:** **Not encoded.** `Linenumber` is an `Int` from `language-docker`. A positive-line newtype would have to be threaded through every rule and formatter.

---

## Suspected bugs

These are listed only, not fixed.

- **B1. DL3000 crashes on a short relative WORKDIR.**
  `isWindowsAbsolute` calls `Text.index path 0` and `Text.index path 1`
  without a length check. `DL3045.isWindowsAbsolute` does it safely with
  `uncons`.
  ```Dockerfile
  FROM debian:1
  WORKDIR a
  ```
  The same happens with `WORKDIR ""`. Output:
  `Data.Text...index: Index too large`, exit code 1, and no report at all.
- **B2. DL3021 crashes when the COPY target is an empty quoted string.**
  The `Text.null` guard runs before `dropQuotes`.
  ```Dockerfile
  FROM debian:1
  COPY a b ""
  ```
  Output: `Data.Text.last: empty input`.
- **B3. Only one ShellCheck finding is reported per RUN instruction.**
  The Shellcheck rule collects comments with `Set.fromList`, and
  `Ord CheckFailure` compares only the line, so all but one are dropped.
  ```Dockerfile
  FROM debian:1
  RUN echo `ls` $(ls) $1
  ```
  ShellCheck reports SC2046, SC2006, SC2046 and SC2086. hadolint prints only
  SC2086.
- **B4. DL4006 false positive when PowerShell is given by path.**
  ```Dockerfile
  FROM debian:1
  SHELL ["/usr/bin/pwsh", "-c"]
  RUN Get-Item foo | Select-Object bar
  ```
  This reports DL4006. With `SHELL ["pwsh", "-c"]` it does not. ShellCheck
  itself is skipped in both cases (`isInfixOf` versus `isPrefixOf`, see I28).
- **B5. A malformed config file is reported as an escaped Haskell string.**
  `app/Main.hs:92` uses `hPrint`, so the message shows `\n` and `\t`
  escapes and is wrapped in quotes. Linting then continues as if no config
  file existed.
- **B6. A missing `--config` file is an uncaught exception.**
  `hadolint -c /nonexistent.yaml Dockerfile` dies with `withBinaryFile: does
  not exist` and a Haskell backtrace. `readConfig` does not catch it.
- **B7. Shell completion for `--format` omits `gnu`.**
  The `completeWith` list in `Commandline.hs:155-166` lacks it, although the
  help text and the parser accept it.
- **B8. `COPY --from=<digits><junk>` is accepted as a stage index (DL3022).**
  `Read.decimal` ignores the trailing text, so `COPY --from=0abc a /b`
  raises no DL3022.
- **B9. `# hadolint stage ignore=` does not cover the stage's own FROM line.**
  The lookup uses keys strictly less than the failure line, and the FROM
  line is the key.
  ```Dockerfile
  # hadolint stage ignore=DL3006
  FROM debian
  ```
  This still reports DL3006 on line 2.
- **B10. DL3009 tracks `docker-clean` removal but never uses it.**
  `rememberDockerClean` sets `dockerClean = False` when a RUN removes
  `/etc/apt/apt.conf.d/docker-clean` or sets `Keep-Downloaded-Packages`, but
  no code ever reads `dockerClean`. The detection in `disabledDockerClean`
  therefore has no effect on the output. The field and the detection are
  left in place.
