# Invariants in hadolint

This file lists properties that the code under `src/` and `app/` depends on
for correctness but that the compiler does not check (or did not check before
this change). Line numbers refer to the code *before* the encoding step unless
stated otherwise.

Each entry also has a **Status** line that says whether the invariant is now
checked by the compiler (*Encoded*) and how, or why it was left alone (*Not
encoded*). A summary is at the end of this file.

Format of each entry:

- **Invariant** – what must hold
- **Where** – the places that matter
- **Upheld today** – how the property is kept true at present
- **If broken** – what goes wrong

---

## Configuration and command line

### I1. The severity name parsers agree with each other and with the CLI completion list

- **Invariant:** `readEitherSeverity` and `readMaybeSeverity` accept the same
  set of names and map them to the same `DLSeverity`. The `--failure-threshold`
  completion list contains the same names.
- **Where:** `src/Hadolint/Rule.hs:41-57` (two hand-written copies of the
  table); `src/Hadolint/Config/Commandline.hs:267-274` (completion list);
  used from `Rule.hs:36` (YAML), `Commandline.hs:259` (CLI),
  `Config/Environment.hs:118` (env var `HADOLINT_FAILURE_THRESHOLD`).
- **Upheld today:** by hand. The two parsers are copies of the same table.
- **If broken:** the same severity name means different things in the config
  file, on the command line and in the environment. For example, a new name
  could be accepted by `--failure-threshold` but silently ignored in
  `HADOLINT_FAILURE_THRESHOLD`.
- **Status:** **Encoded.** `src/Hadolint/Rule.hs` now has a single table, `severityNames`, built from a total function `severityName :: DLSeverity -> Text` over `[minBound .. maxBound]` (`DLSeverity` now derives `Enum, Bounded`), plus the alias `"none"`. `readMaybeSeverity` is a `lookup` in it, `readEitherSeverity` is defined in terms of `readMaybeSeverity`, `Pretty` uses `severityName`, and the `--failure-threshold` completion list in `Commandline.hs` is `map fst severityNames`. A new constructor without a name is reported by `-Wincomplete-patterns`. The accepted names, their order in the completion list and the error message are unchanged.

### I2. Output format names: the parser and the printer are inverses

- **Invariant:** for every `OutputFormat` constructor `f`,
  `readMaybeOutputFormat (pretty f) == Just f`, and every constructor has
  a name.
- **Where:** `src/Hadolint/Formatter/Format.hs:43-53` (`Pretty`),
  `:77-88` (`readMaybeOutputFormat`); completion list in
  `src/Hadolint/Config/Commandline.hs:155-165`; help text
  `Commandline.hs:150-154`.
- **Upheld today:** by hand. The two tables are kept in the same order.
- **If broken:** `--verbose` prints a format name that the user cannot type
  back in, or a new format is printable but not selectable (or the other way
  round). The completion list is already out of sync (see B5).
- **Status:** **Encoded** for the parser and the printer. `OutputFormat` derives `Enum, Bounded`. A total function `outputFormatName` (exported from `Hadolint.Formatter.Format`) is the only table, and both `Pretty` and `readMaybeOutputFormat` (a `lookup` over `[minBound .. maxBound]`) are derived from it. **Not encoded** for the shell completion list: deriving it from the table would add `gnu` to the completions, which changes behaviour (B5). It stays a literal list.

### I3. Label type names: the parser and the printer are inverses

- **Invariant:** for every `LabelType` `t`, `readEitherLabelType (pretty t) == Right t`.
  `""` is an extra alias for `RawText`.
- **Where:** `src/Hadolint/Rule.hs:121-130` and `:142-149`.
- **Upheld today:** by hand.
- **If broken:** the label schema printed with `--verbose` cannot be passed
  back as configuration.
- **Status:** **Encoded.** `LabelType` derives `Enum, Bounded`. A total `labelTypeName` is the canonical table. `labelTypeNames` adds the `""` alias, `readEitherLabelType` looks names up in it, and `Pretty` uses `labelTypeName`.

### I4. `PartialConfiguration` / `Configuration` fields are combined field by field, by position

- **Invariant:** every place that builds a `PartialConfiguration` or
  `Configuration` positionally passes the arguments in declaration order. Several
  fields share a type (five `Maybe Bool` / `Bool` fields, five `[RuleCode]`
  fields), so the type checker cannot see a swap.
- **Where:** `src/Hadolint/Config/Configuration.hs:44-60` (`Default
  Configuration`), `:62-77` (`applyPartialConfiguration`), `:150-167`
  (`Semigroup PartialConfiguration`, 14 positional variables `a1..a14` /
  `b1..b14`), `:169-185` (`Monoid`); `src/Hadolint/Config/Environment.hs:18-33`;
  `src/Hadolint/Config/Commandline.hs:97-111`.
- **Upheld today:** by careful ordering. The record has 14 fields.
- **If broken:** e.g. swapping `parseErrorList` and `parseWarningList`, or
  `partialStrictLabels` and `partialDisableIgnorePragma`, compiles and silently
  makes `--error X` behave like `--warning X`.
- **Status:** **Encoded.** Every construction of `Configuration`, `PartialConfiguration` and `OverrideConfig` with fields of different meaning now uses named fields: `Default Configuration`, `applyPartialConfiguration`, `Semigroup`/`Monoid PartialConfiguration`, `Semigroup OverrideConfig` (`Configuration.hs`), `getConfigFromEnvironment` (`Environment.hs`, plain `do`) and `parseConfiguration` (`Commandline.hs`, now `ApplicativeDo`). Swapping two same-typed fields is now visible in the code, because each value is assigned to a field by name. All fields are strict (`StrictData`), so leaving one out is a compile error. The order of the `ApplicativeDo` statements is the order of the old `<*>` chain, so `--help` is unchanged (checked byte for byte).

### I5. Precedence between configuration sources: later sources win for scalars, lists are appended

- **Invariant:** for `Maybe` fields the right operand of `<>` wins (`b <|> a`).
  For lists and sets both operands are kept. The failure threshold also has
  "right wins" semantics, but only because `Semigroup DLSeverity` is
  `_ <> s2 = s2` and it goes through `Maybe`'s semigroup (`a14 <> b14`).
- **Where:** `src/Hadolint/Config/Configuration.hs:150-167`,
  `src/Hadolint/Rule.hs:59`; the order `env <> file <> commandline` is in
  `app/Main.hs:77`.
- **Upheld today:** by convention, and implicitly through an instance on
  `DLSeverity`.
- **If broken:** the command line no longer overrides the config file. Changing
  `Semigroup DLSeverity` (for example to "most severe wins", which is a natural
  choice) would silently change how `failure-threshold` is resolved.
- **Status:** **Partly encoded.** The failure threshold no longer goes through `Semigroup DLSeverity`. `Semigroup PartialConfiguration` now says `partialFailureThreshold b <|> partialFailureThreshold a`, like the other scalar fields, so "right wins" is visible in one place and no longer depends on an instance in another module. The order of the configuration sources in `Main.hs` (`env <> file <> commandline`) is a deliberate choice, not something to encode in types.

### I6. `Monoid` instances must satisfy the identity laws

- **Invariant:** `x <> mempty == x`.
- **Where:** `src/Hadolint/Rule.hs:59-61` (`mempty = DLIgnoreC`, `x <> mempty = DLIgnoreC`),
  `src/Hadolint/Formatter/Format.hs:55-59` (`mempty = TTY`, `x <> mempty = TTY`).
- **Upheld today:** not upheld. Both instances break the right-identity law.
  Nothing in the code base uses them as monoids at the moment.
- **If broken:** any `mconcat`/`foldMap` over severities or formats would return
  `DLIgnoreC` / `TTY` instead of the last element.
- **Status:** **Encoded** by removing the two lawless instances, `Monoid DLSeverity` and `Monoid OutputFormat`, which nothing used. The lawful `Semigroup` instances ("last wins") stay. Any future `mempty`/`mconcat` on these types is now a type error instead of a wrong answer.

### I7. `runLint` is only called with at least one Dockerfile

- **Invariant:** `dockerfiles cmd` is non-empty when `runLint` runs.
- **Where:** `app/Main.hs:48` (`NonEmpty.fromList`), checked by clause ordering
  at `app/Main.hs:56-60` (`execute ... {dockerfiles = []}` comes before the
  generic clause).
- **Upheld today:** by the order of the pattern clauses in `execute`.
- **If broken:** reordering the clauses, or calling `runLint` from somewhere
  else, crashes with `NonEmpty.fromList: empty list`.
- **Status:** **Encoded.** `runLint` now takes `NonEmpty FilePath`. `execute` gets it from `NonEmpty.nonEmpty (dockerfiles cmd)` and prints "Please provide a Dockerfile" on `Nothing`. `NonEmpty.fromList` is gone from `app/Main.hs`, and the clause order no longer matters for safety. The `--version` clause still comes first, as before.

### I8. `lint` returns exactly one result per input file, in order

- **Invariant:** `length (lint c xs) == length xs`, and the results are in input
  order. `lintIO` depends on this to turn the result back into a
  `NonEmpty` with `NonEmpty.fromList`.
- **Where:** `src/Hadolint/Lint.hs:34`, `:44-56`.
- **Upheld today:** `lint` is written as a list comprehension that maps 1:1.
- **If broken:** `lintIO` would crash on an empty result, or results would
  be attributed to the wrong file.
- **Status:** **Encoded.** `lint` is now `Traversable t => Configuration -> t (Text, Either Error Dockerfile) -> t (Result ...)`, so the output has the same shape as the input. `lintIO` is `lint config <$> traverse parseFile dFiles` on the `NonEmpty`, without `NonEmpty.fromList`. The parallel strategy is `parTraversable rseq`, which is what `parList rseq` is defined as. Existing callers that pass a list (tests, `embedded.hs` through `analyze`) are unaffected.

### I9. Severity overrides have a fixed precedence: error > warning > info > style

- **Invariant:** if a rule code appears in more than one override list, the
  most severe override wins. Ignores (`ignoreRules`, and any failure whose
  severity is `DLIgnoreC`) are applied after the overrides.
- **Where:** `src/Hadolint/Lint.hs:66-87`. Precedence comes only from the
  order of function composition in `correctSeverity`.
- **Upheld today:** by the order of composition.
- **If broken:** reordering the composition changes which override wins.
- **Status:** **Not encoded.** The precedence is a short, local composition of four functions in one place. Encoding it in types (e.g. one override map instead of four lists) would change the configuration types and their YAML/CLI parsing for little gain. The behaviour is covered by the existing tests and the regression corpus.

### I10. The exit status depends on the derived `Ord DLSeverity`, which depends on constructor order

- **Invariant:** the constructors of `DLSeverity` are declared from most severe
  to least severe, so `severity f <= cutoff` means "at least as severe as the
  threshold".
- **Where:** `src/Hadolint/Rule.hs:20-26` (derived `Ord`), `app/Main.hs:25-29`.
- **Upheld today:** by the declaration order of the constructors.
- **If broken:** reordering the constructors (for example alphabetically)
  inverts `--failure-threshold`.
- **Status:** **Not encoded** (documented). The derived `Ord` is the natural encoding. A hand-written rank function would only move the same fact elsewhere. A comment on `DLSeverity` in `Rule.hs` now says that the declaration order is significant.

---

## Linting pipeline

### I11. A `Result` has either parse errors or check failures, never both; parse errors hold exactly one bundle

- **Invariant:** `errors` is non-empty only if `checks` is empty, and it then
  holds exactly one element.
- **Where:** `src/Hadolint/Formatter/Format.hs:91-101` (`toResult`),
  `app/embedded.hs:49-56` (builds `Result` itself), `app/Main.hs:25-29`
  (`noFailure`), all formatters.
- **Upheld today:** `toResult` and `embedded.hs` are the only producers.
- **If broken:** formatters print a file both as unparsable and as linted.
- **Status:** **Not encoded.** Replacing `Result` with a sum type (`ParseFailed bundle | Linted failures`) would make this impossible to break. But `Result` is a public type, built and pattern-matched by every formatter, by `Main.hs` and by many tests (which may only change if a type change *requires* it). The change would touch about 15 modules for a property that only two producers have to maintain. I12 removes one of those two producers' duplicated logic instead.

### I12. Failures are reported sorted by line, with the sort repeated wherever a `Result` is built

- **Invariant:** `checks` is sorted by line number (with `Seq.unstableSort`,
  which is deterministic for a given input order). Every place that builds a
  `Result` must apply the same sort.
- **Where:** `src/Hadolint/Formatter/Format.hs:101`; the logic is duplicated in
  `app/embedded.hs:56`.
- **Upheld today:** two copies of the same expression.
- **If broken:** the web/WASM build reports failures in a different order from
  the CLI.
- **Status:** **Encoded** by removing the duplicate. `app/embedded.hs` now builds its result with `Format.toResult`, the same function the CLI uses, so the sort and the `errors`/`checks` split cannot drift apart. (The `hadolint-embedded` executable only builds for wasm32. The new `doLint` was type-checked against the library separately.)

### I13. `Ord CheckFailure` compares only the line number

- **Invariant (assumed by the code but false):** `Ord` should agree with `Eq`.
  It does not: `compare a b == EQ` for any two failures on the same line.
- **Where:** `src/Hadolint/Rule.hs:95-96`; relied on by `Seq.unstableSort`
  (`Format.hs:101`, `embedded.hs:56`) and by `Set.fromList` in
  `src/Hadolint/Rule/Shellcheck.hs:49`.
- **Upheld today:** not upheld.
- **If broken:** `Set CheckFailure` merges all failures on the same line into
  one. This causes bug B1.
- **Status:** **Not encoded.** Making `Ord` agree with `Eq` (or removing it and sorting with `unstableSortBy (comparing line)`) would change the output: the Shellcheck rule depends on the line-only `Ord` to collapse its findings (B1), and changing that changes what is reported. It is left as is and listed as a bug.

### I14. Line-ignore pragmas apply to the line after the comment; stage-ignore pragmas are keyed on the `FROM` line

- **Invariant:** `# hadolint ignore=` is stored under `line + 1`.
  `# hadolint stage ignore=` is stored under `line + 1` and is expected to be
  the line of the next `FROM`. Each `FROM` line inserts an empty entry unless a
  pragma already claimed it. A failure on line `L` uses the entry with the
  greatest key `< L`.
- **Where:** `src/Hadolint/Pragma.hs:22-41`, `src/Hadolint/Process.hs:114-120`.
- **Upheld today:** by convention. The pragma must sit on the line directly
  above `FROM`.
- **If broken:** see bugs B3 and B4.
- **Status:** **Not encoded.** The keying scheme is the source of bugs B3 and B4. Any type-level change that made the scheme "correct" would change which failures are ignored.

### I15. `stageIgnores` takes `last` of a list that is non-empty only because `0` is prepended

- **Invariant:** the list passed to `last` is non-empty.
- **Where:** `src/Hadolint/Process.hs:117-118`.
- **Upheld today:** the list literal `0 : [...]`.
- **If broken:** removing the sentinel crashes with `Prelude.last: empty list`
  for failures before the first `FROM`.
- **Status:** **Encoded.** `stageIgnores` in `Process.hs` now uses `IntMap.lookupLT line`, which returns `Maybe` and needs no sentinel. This is the same as before for every line number the parser can produce (they start at 1, so the old sentinel key `0` was never a real entry below a real line). The regression corpus, which includes the stage-pragma examples from B3/B4, gives identical output.

### I16. Pragma rule lists are never empty

- **Invariant:** the `ignore=` parsers return at least one rule code.
- **Where:** `src/Hadolint/Pragma.hs:84` (`sepBy1`); the callers re-check this with
  `Just ignores@(_ : _)` at `Pragma.hs:27`, `:36`, `:49`.
- **Upheld today:** by the parser, and checked again at runtime by the callers.
- **If broken:** none today (the check is redundant), but the two places must be
  kept consistent.
- **Status:** **Encoded.** The pragma parsers (`parseIgnorePragma`, `parseStageIgnorePragma`, `parseGlobalIgnorePragma` and the internal parsers) now return `NonEmpty Text`, built as `(:|) <$> ruleName <*> many (sep >> ruleName)`, which is the definition of `sepBy1`. The redundant runtime checks `ignores@(_ : _)` are gone. A small helper `toRuleSet` turns the list into the set.

### I17. Only failures with a non-ignore severity reach the formatters

- **Invariant:** no `CheckFailure` with `severity == DLIgnoreC` is passed to a
  formatter.
- **Where:** filtered in `src/Hadolint/Lint.hs:86-87`; formatters fall back to
  `""` for it: `src/Hadolint/Formatter/Format.hs:110`,
  `Formatter/Codeclimate.hs:111`, `Formatter/TTY.hs:56`.
- **Upheld today:** `fixSeverity` filters them out.
- **If broken:** reports would contain an empty `level` / `severity`.
- **Status:** **Not encoded.** A separate "reportable severity" type without `DLIgnoreC` would have to go through `CheckFailure`, which every rule, formatter and test builds. The filter is in one place (`fixSeverity`) and the fallbacks are harmless.

### I18. Every rule module is registered exactly once in `Process.failures`

- **Invariant:** every module `Hadolint.Rule.*` listed in `hadolint.cabal`
  appears in `Process.failures`, and every rule's `code` is unique and matches
  its module name.
- **Where:** `src/Hadolint/Process.hs:136-212`, `hadolint.cabal`, every
  `src/Hadolint/Rule/DL*.hs` (`code = "DL...."`).
- **Upheld today:** by hand, and by per-rule tests that use the full pipeline.
- **If broken:** a rule that is not registered never runs. Duplicate codes
  make ignore pragmas and overrides apply to the wrong rule.
- **Status:** **Not encoded.** Enforcing it would need Template Haskell or a generated registry. That would make adding a rule harder to read, not easier. The per-rule test modules exercise the full `Process.run` pipeline, so a rule that is not registered fails its tests.

### I19. Rule codes only contain the characters `DLSC0-9`

- **Invariant:** every code that a rule emits can be written in an ignore pragma.
- **Where:** `src/Hadolint/Pragma.hs:86-89` (`ruleName` only accepts
  `DLSC0123456789`); codes are arbitrary `Text` through `IsString RuleCode`
  (`Rule.hs:81-82`) and `Shellcheck.hs:197` (`"SC" ++ show code`).
- **Upheld today:** by convention.
- **If broken:** a rule with another character in its code cannot be ignored
  with a pragma.
- **Status:** **Not encoded.** A smart constructor for `RuleCode` would mean replacing the `IsString` literals in all ~70 rule modules, or checking at runtime. The convention is uniform today.

---

## Shell helpers

### I20. `shellBasename` uses `last` on the result of `splitOn`

- **Invariant:** `Text.splitOn "/"` never returns an empty list.
- **Where:** `src/Hadolint/Shell.hs:122`.
- **Upheld today:** by the library: `splitOn` with a non-empty separator
  always returns at least one element.
- **If broken:** `Prelude.last` crash.
- **Status:** **Encoded** by making the function total. `shellBasename = Text.takeWhileEnd (/= '/')`, which gives the same result as `last . splitOn "/"` for every input, without `last`.

### I21. `getAllFlags` calls `Text.tail` only after checking for a `-` prefix

- **Invariant:** `Text.tail` is only applied to a non-empty argument.
- **Where:** `src/Hadolint/Shell.hs:268-273`.
- **Upheld today:** by the order of the guards (`isPrefixOf "-"` before `tail`).
- **If broken:** `Text.tail: empty input` crash.
- **Status:** **Encoded.** The guard is now `| Just short <- Text.stripPrefix "-" arg`, so the check and the use of the remainder are one step, and `Text.tail` is gone.

### I22. `CmdPart.partId` values are increasing in argument order and unique

- **Invariant:** the id of a flag's value is the smallest id greater than the
  flag's id (`getValueId`). Flags derived from the same argument share that
  argument's id.
- **Where:** `src/Hadolint/Shell.hs:241-301` (`extractAllArgs`, `getValueId`,
  `getFlagArg`, `dropFlagArg`, `getArgsNoFlags`).
- **Upheld today:** ShellCheck assigns token ids in source order.
- **If broken:** `getFlagArg` returns the wrong value (e.g. `useradd -u`).
- **Status:** **Not encoded.** This is a property of ShellCheck's AST (ids in source order), which hadolint does not control. A newtype would not express "increasing in source order".

---

## Rules

### I23. DL3059 reads record fields of `Acc` that do not exist for `Empty`

- **Invariant:** `flags (state st)` and `count (state st)` are only evaluated
  when the state is `Acc`.
- **Where:** `src/Hadolint/Rule/DL3059.hs:24-31`.
- **Upheld today:** by guard order: the `state st == Empty` guard comes first.
- **If broken:** "No match in record selector flags" crash on the second `RUN`.
- **Status:** **Encoded.** DL3059 now keeps `Maybe PrevRun` as its state (`PrevRun {flags, count}`), and the `RUN` case pattern-matches on `Just (PrevRun prevFlags prevCount)`. Without the `Empty` constructor, no selector can fail. The case structure gives the same decisions as the old guards: fail only if there was a previous `RUN` with equal flags and both commands have ≤ 2 commands; otherwise remember the current `RUN`. In addition, `hadolint.cabal` now passes `-Werror=incomplete-record-selectors` to the library and the `hadolint` executable (the flag exists since GHC 9.10; `base >= 4.20` already requires that). Any future use of a selector that can fail, like the old DL3059 code, is now a compile error. Verified by temporarily adding `current a` to DL3045, which was rejected.

### I24. Rule state types `data Acc = Acc {..} | Empty` have fields that are valid only in one state

- **Invariant:** the fields of `Acc` exist only once the first relevant
  instruction has been seen. `Empty` is the state before that.
- **Where:** `Rule/DL3009.hs:10-17`, `DL3010.hs:13-17`, `DL3022.hs:8-11`,
  `DL3033.hs:12-19`, `DL3041.hs:12-20`, `DL3042.hs:17-25`, `DL3045.hs:14-24`,
  `DL3060.hs:10-15`, `DL3066.hs:11-17`, `Shellcheck.hs:14-22`.
- **Upheld today:** these modules only read the fields by pattern matching
  (DL3059 is the exception, see I23).
- **If broken:** using a field selector crashes at runtime.
- **Status:** **Encoded** for selector use, by the same `-Werror=incomplete-record-selectors` flag (see I23): these fields can now only be read by pattern matching, which the compiler checks for exhaustiveness. The `Acc {..} | Empty` types themselves were left alone. Turning each into `Maybe Acc` would be a mechanical rewrite of ten rules with no further safety gain once selector use is checked.

### I25. DL4001 encodes "curl" and "wget" as the integers 0 and 1

- **Invariant:** the `IntSet` holds only 0 (curl) and 1 (wget), so
  `size >= 2` means "both tools seen".
- **Where:** `src/Hadolint/Rule/DL4001.hs:22`, `:30-36`.
- **Upheld today:** by the single `if w == "curl" then 0 else 1`.
- **If broken:** adding a third tool to the filter would make
  `size >= 2` fire for e.g. curl and httpie.
- **Status:** **Encoded.** DL4001 now uses `data Tool = Curl | Wget` and a `Set Tool`. Recognising a tool (`toTool`) and "both seen" (`bothTools`, which checks membership of both) are explicit. The rule fires under exactly the same conditions.

### I26. In DL3033/DL3041 the empty string stands for "stage has no alias"

- **Invariant:** `stageAliases` maps a stage index to its alias, or to `""` if it
  has none. An image name is never `""`.
- **Where:** `src/Hadolint/Rule/DL3033.hs`, `src/Hadolint/Rule/DL3041.hs`
  (`als Nothing = ""`, `Map.filter (== imageName image)`).
- **Upheld today:** the Dockerfile parser never produces an empty image name.
- **If broken:** a stage without an alias would be treated as the parent of an
  image named `""`.
- **Status:** **Not encoded.** Changing to `Map Int (Maybe Text)` is behaviour-preserving only if an image name is never `""`. That holds for the parser today, but the gain is small, and DL3033/DL3041 are better addressed together (I27).

### I27. DL3033 and DL3041 are two copies of the same state machine

- **Invariant:** the stage, `ENV` and `ARG` tracking in DL3033 (yum) and DL3041
  (dnf) must behave the same.
- **Where:** `src/Hadolint/Rule/DL3033.hs`, `src/Hadolint/Rule/DL3041.hs`
  (`registerEnvs`, `registerArg`, `newStage`, `envDefined`).
- **Upheld today:** by copy and paste.
- **If broken:** a fix in one rule does not reach the other.
- **Status:** **Not encoded.** Extracting a shared module for the two rules is a refactoring, not a type-level encoding. It would also change the code that both rules' tests exercise. Noted for a future refactor.

### I28. DL3009 uses a placeholder `scratch` image when there is no `FROM`

- **Invariant:** when `RUN` comes before any `FROM`, the state uses
  `emptyImage` as the current stage, so that the rule still reports something.
- **Where:** `src/Hadolint/Rule/DL3009.hs:62-69`, `:100-103`.
- **Upheld today:** by a sentinel value.
- **If broken:** a real `FROM scratch` stage could be confused with "no stage".
- **Status:** **Not encoded.** Replacing the sentinel with `Maybe BaseImage` would affect how `forgets` entries are compared with `lastFrom`, and so which `RUN`s before the first `FROM` are reported. That risks a behaviour change for a degenerate input.

### I29. DL3021 calls `Text.last` on the target path after stripping quotes

- **Invariant (assumed but false):** the target is non-empty after
  `dropQuotes`. The guard checks that it is non-empty *before* the quotes
  are dropped.
- **Where:** `src/Hadolint/Rule/DL3021.hs:20-22`.
- **Upheld today:** not upheld (see B2).
- **If broken:** crash.
- **Status:** **Not encoded**, on purpose. Making the function total changes a crash into a lint result, which is a behaviour change (B2).

### I30. The Shellcheck rule's `Empty` state behaves like the default shell options

- **Invariant:** while no `FROM`/`ARG`/`ENV`/`SHELL`/pragma has been seen, the
  rule runs ShellCheck with `defaultShellOpts`. Each `stageOpts` entry for
  `stageIdx` mirrors `opts`.
- **Where:** `src/Hadolint/Rule/Shellcheck.hs:44-45`, and the functions
  `newStage`, `addVars`, `setShell`, `shellPragma`.
- **Upheld today:** every state transition updates `opts` and
  `stageOpts ! stageIdx` together.
- **If broken:** a later `FROM <stage>` inherits shell options that are out of date.
- **Status:** **Not encoded.** Folding `Empty` into an initial `Acc` changes when `stages`/`stageIdx` are created, which affects how a later `FROM <alias>` is resolved. The state machine is intricate, and it is not covered well enough by tests to restructure safely without changing behaviour.

### I31. Formats that always exit successfully

- **Invariant:** if the `codeclimate` or `codacy` format is selected, the
  exit code is always 0. `--no-fail` also forces 0.
- **Where:** `app/Main.hs:31-41`.
- **Upheld today:** by guards in `exitProgram`.
- **If broken:** CI integrations that expect exit code 0 for these formats fail.
- **Status:** **Not encoded.** This is policy, written as three readable guards in one function.

---

## Suspected bugs

These are listed only. None of them is fixed, because fixing them would change
behaviour.

### B1. Only one ShellCheck finding is reported per `RUN` instruction

The Shellcheck rule collects its failures in a `Set CheckFailure`
(`src/Hadolint/Rule/Shellcheck.hs:48-52`). `Ord CheckFailure` compares only
the line (I13), and all findings for one `RUN` share a line, so the set keeps
one of them.

```Dockerfile
FROM debian:12
RUN echo $FOO `ls` && cd $BAR
```

reports only `SC2086` for line 2. ShellCheck itself also reports a second
SC2086, SC2006 (backticks) and SC2164 (`cd` without `|| exit`).

### B2. DL3021 crashes on a quoted empty target

```Dockerfile
FROM debian:12
COPY a b ''
```

(or `COPY a b "`) makes hadolint abort with `Data.Text.last: empty input`
(`src/Hadolint/Rule/DL3021.hs:22`), because `Text.null` is checked before
`dropQuotes`, not after.

### B3. A stage-ignore pragma does not cover its own `FROM` line, but covers the next stage's `FROM`

```Dockerfile
# hadolint stage ignore=DL3006
FROM ubuntu
RUN echo hi
FROM debian
```

reports DL3006 for line 2 (`FROM ubuntu`), and hides DL3006 for line 4
(`FROM debian`, which is in a different stage). The cause is the strict
`x < line` lookup in `Process.hs:117`.

### B4. A stage-ignore pragma that is not directly above `FROM` is silently ignored

```Dockerfile
# hadolint stage ignore=DL3059

FROM ubuntu:1
RUN echo hi
RUN echo ho
```

still reports DL3059 on line 5. The pragma is stored under line 2 (`line + 1`).
The `FROM` on line 3 then inserts an empty entry, which shadows it.

### B5. Shell completion for `--format` does not offer `gnu`

`src/Hadolint/Config/Commandline.hs:155-165` lists every format except `gnu`.
The help text above it does mention `gnu`.
`hadolint --bash-completion-index 2 --bash-completion-word hadolint --bash-completion-word -f --bash-completion-word ''`
does not print `gnu`.

### B6. The help text for `--ignore` describes behaviour that does not exist

`--ignore` says "If present, the ignore list in the config file is ignored"
(`Commandline.hs:209`). In fact the lists are concatenated
(`Configuration.hs:162`): with `ignored: [DL3006]` in the config file and
`--ignore DL3059` on the command line, both rules are ignored.

### B7. `HADOLINT_VERBOSE` does not print which config file was used

`app/Main.hs:72-73` only passes the verbose flag from the command line to
`getConfigFromFile`. `HADOLINT_VERBOSE=1` turns on the rest of the verbose
output, but not the "Configuration file used" line. A config file's own
`verbose: true` cannot do this either, because the file has not been read yet
at that point.

---

## Summary of the encoding step

| ID | Status | Mechanism |
|----|--------|-----------|
| I1 | Encoded | `severityName` (total) + `severityNames` table; parsers and completion list derived |
| I2 | Encoded (except the completion list, see B5) | `outputFormatName` (total); `Pretty` and parser derived |
| I3 | Encoded | `labelTypeName` (total) + `labelTypeNames` table |
| I4 | Encoded | named-field construction everywhere; `ApplicativeDo` for the CLI parser; `StrictData` rejects a missing field |
| I5 | Partly encoded | explicit `<\|>` for the failure threshold, no hidden dependency on `Semigroup DLSeverity` |
| I6 | Encoded | lawless `Monoid DLSeverity` / `Monoid OutputFormat` removed |
| I7 | Encoded | `runLint` takes `NonEmpty`; `NonEmpty.nonEmpty` in `execute` |
| I8 | Encoded | `lint` is `Traversable`-polymorphic; `lintIO` keeps the `NonEmpty` |
| I9, I10 | Not encoded | local and readable; I10 now has a comment |
| I11 | Not encoded | public type used by every formatter and test |
| I12 | Encoded | `embedded.hs` reuses `Format.toResult` |
| I13, I14, I29 | Not encoded | fixing them changes output (B1–B4) |
| I15 | Encoded | `IntMap.lookupLT` instead of `last (0 : ...)` |
| I16 | Encoded | pragma parsers return `NonEmpty Text` |
| I17–I19, I22 | Not encoded | cost far greater than benefit / outside hadolint's control |
| I20, I21 | Encoded | `takeWhileEnd`, `stripPrefix` instead of `last` / `Text.tail` |
| I23, I24 | Encoded | DL3059 state is `Maybe PrevRun`; `-Werror=incomplete-record-selectors` in `hadolint.cabal` |
| I25 | Encoded | `data Tool = Curl \| Wget` in DL4001 |
| I26–I28, I30, I31 | Not encoded | sentinels or duplication whose removal risks behaviour changes, or plain policy |

### How "no behaviour change" was checked

- The full unit test suite passes (809 examples), without any change to the
  test code. None of the type changes required one.
- A regression corpus was run with the original binary and the new binary,
  and the outputs were compared byte for byte (after masking the timestamps that
  the JUnit formatter writes). The corpus has about 1900 Dockerfiles extracted
  from the test specs, plus hand-written files that exercise pragmas, stages,
  ONBUILD, labels, parse errors and the two crashes. For each file it records
  stdout+stderr and the exit code: per file with the TTY format; per file with a
  rich set of CLI options; all files at once in each of the 10 formats; with a
  config file; with every environment variable set; with `-V` and `-o`; with
  every `--failure-threshold` value; and for `--help`, `--version`, no
  arguments, invalid format/label/threshold, stdin, a missing file, an invalid
  config file, and shell completion for `-f`, `-t` and `--require-label`. All
  3841 outputs were identical.
