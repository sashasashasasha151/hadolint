# Invariants in hadolint

Properties the code relies on for correctness that the compiler does not
check. Found by reading everything under `src/` and `app/`.

In each entry, "Where" refers to the tree **as it was before any change**
(step 1), and the "Status" line refers to the tree as it is now (step 2).

Summary of step 2: encoded I1, I4, I6, I7, I9, I12, I16, I17, I19, I21,
I22, I23, I29; partly encoded I2, I13, I24, I27; not encoded I3, I5, I8,
I10, I11, I14, I15, I18, I20, I25, I26, I28, I30, I31. No behaviour was
changed and none of the suspected bugs was fixed.

## Command line, configuration, results

### I1 — The list of Dockerfiles to lint is never empty

`lintIO` takes and returns a `NonEmpty`, but both ends are built from plain
lists with the partial `NonEmpty.fromList`.

- Where: `app/Main.hs:48` (`NonEmpty.fromList $ dockerfiles cmd`),
  `app/Main.hs:58-60` (the guard), `src/Hadolint/Lint.hs:33-34`
  (`NonEmpty.toList` then `NonEmpty.fromList (lint ...)`).
- Upheld by: the order of the clauses of `execute`: the `dockerfiles = []`
  clause comes before the one that calls `runLint`. In `lintIO`, by `lint`
  happening to return one result per input.
- If broken: `NonEmpty.fromList: empty list` crash instead of
  "Please provide a Dockerfile".
- Status: **Encoded.** `execute` (`app/Main.hs:58-61`) turns the list into a
  `NonEmpty` with `NonEmpty.nonEmpty` and `runLint` now takes that `NonEmpty`
  as an argument, so the "no file" case and the lint case are the two branches
  of one `case` instead of two clauses that must stay in order. `lintIO`
  (`src/Hadolint/Lint.hs:32`) maps over the `NonEmpty` directly through the new
  `lintEach :: Traversable t => ... -> t input -> t result`
  (`src/Hadolint/Lint.hs:51-63`), which keeps the shape of its input. Both
  `NonEmpty.fromList` calls are gone. `lint` keeps its list type and is
  `lintEach` at lists.

### I2 — A `Result` holds either one parse error or checks, never both; checks are sorted by line

- Where: `src/Hadolint/Formatter/Format.hs:91-101` (`Result`, `toResult`),
  `app/Main.hs:25-29` (`noFailure` has three clauses for a two-state value),
  `app/embedded.hs:49-56` (`doLint` re-implements `toResult`, including the
  sort), every formatter (`errors <> checks`).
- Upheld by: `toResult` being the only producer in `src/`; `doLint` copying
  it by hand.
- If broken: a result with both fields set exits non-zero regardless of
  `--failure-threshold` (`noFailure`'s last clause); unsorted checks change
  the order of every report; if `doLint` drifts from `toResult` the web
  linter reports differently from the CLI.
- Status: **Partly encoded.** `app/embedded.hs:48-51` now calls
  `Format.toResult` instead of repeating it, so there is one producer of
  `Result` and one place that sorts. (That file only builds for wasm32; the
  change was type-checked natively against a stub of `GHC.Wasm.Prim`.)
  **Not encoded:** the shape of `Result` itself. Making it
  `Either parseError checks` would be the honest type, but `Result (..)` is
  exported API, every formatter and the test helpers build and match it by
  constructor, and the change would touch ten modules to remove a state that
  no code path produces.

### I3 — Configuration sources are merged in the order environment, file, command line

Later sources win for scalar settings and are appended for list settings.

- Where: `app/Main.hs:72-75`, `src/Hadolint/Config/Configuration.hs:150-167`
  (`b <|> a` for `Maybe`, `a <> b` for lists).
- Upheld by: the order of the operands of `<>` in `main`, and by `b <|> a`
  having its operands swapped in exactly the scalar fields.
- If broken: a config file overrides a command-line flag, or the order of
  `formats` (and so which format goes to which `--output`) changes.
- Status: **Not encoded.** The order is the meaning of the three operands of
  one `<>`; a type per source (`FromEnv`, `FromFile`, `FromCli`) would add
  three wrappers to guard a single line. The merge is now documented on the
  `Semigroup` instance and written field by field (see I4), which makes the
  "right operand wins" direction visible.

### I4 — `PartialConfiguration` and `Configuration` are built positionally, and neighbouring fields have the same type

Five consecutive `[RuleCode]` fields (error, warning, info, style, ignore)
and five `Maybe Bool` fields are filled in by position in six places.

- Where: `src/Hadolint/Config/Commandline.hs:97-112`,
  `src/Hadolint/Config/Environment.hs:19-34`,
  `src/Hadolint/Config/Configuration.hs:44-59` (`def`), `:62-79`
  (`applyPartialConfiguration`), `:150-167` (`<>`), `:169-185` (`mempty`).
- Upheld by: every one of those lists being in the same order as the record
  declaration.
- If broken: swapping two lines (say `parseErrorList` and `parseWarningList`,
  or `HADOLINT_NOFAIL` and `HADOLINT_VERBOSE`) type-checks and silently makes
  `--error` mean `--warning`. In `<>`, mixing up `aN`/`bN` merges one setting
  into another.
- Status: **Encoded.** All six construction sites now use named fields, so the
  compiler pairs every value with its field: `def`,
  `applyPartialConfiguration`, `<>` and `mempty` in
  `src/Hadolint/Config/Configuration.hs:48-91,165-204` use record syntax, as do
  the `OverrideConfig` instances (`:245-261`); `parseConfiguration`
  (`src/Hadolint/Config/Commandline.hs:102-117`) and
  `getConfigFromEnvironment` (`src/Hadolint/Config/Environment.hs:18-34`) bind
  each parser to the field name and finish with `PartialConfiguration {..}`.
  `Parser` is not a monad, so `Commandline.hs` turns on `ApplicativeDo`; the
  effects run in the same order (`--help` output is byte-identical). Because
  the package uses `StrictData`, leaving a field out of any of these is a
  compile error, so adding a setting now fails to build until every site
  handles it.

### I5 — `Configuration` and `PartialConfiguration` have the same fields

Every setting exists twice (`x` and `partialX`) and
`applyPartialConfiguration` must map each one to its twin with the right
merge (replace for scalars, append for collections).

- Where: `src/Hadolint/Config/Configuration.hs:25-42`, `:130-147`, `:62-79`.
- Upheld by: convention.
- If broken: a setting is parsed but never reaches the linter.
- Status: **Not encoded.** The type-level answer is one record parameterised
  over a functor (`ConfigurationF Maybe` / `ConfigurationF Identity`), but the
  two halves do not line up that simply (lists are not wrapped in `Maybe`, and
  merging differs per field), and every test and rule that reads
  `Configuration` would have to unwrap `Identity`. I4 covers the practical
  risk: a new field cannot be forgotten at a construction site.

### I6 — The name tables of `DLSeverity`, `OutputFormat` and `LabelType` agree

Each type has a parser and a printer written as separate clause lists, and
for severities the parser exists twice.

- Where: `src/Hadolint/Rule.hs:41-48` (`readEitherSeverity`), `:50-57`
  (`readMaybeSeverity`), `:66-71` (`Pretty`);
  `src/Hadolint/Formatter/Format.hs:43-53` (`Pretty OutputFormat`), `:77-88`
  (`readMaybeOutputFormat`); `src/Hadolint/Rule.hs:121-130`
  (`readEitherLabelType`), `:142-149` (`Pretty LabelType`);
  the hand-written completion and help lists in
  `src/Hadolint/Config/Commandline.hs:150-165` and `:262-274`.
- Upheld by: convention. The printers are checked for exhaustiveness, the
  parsers are not (they end in a catch-all).
- If broken: a value is accepted by `--failure-threshold` but not by
  `HADOLINT_FAILURE_THRESHOLD` (they use different parsers); a format prints
  under one name in `--verbose` and parses under another; a new constructor
  can never be selected.
- Status: **Encoded** for parsing versus printing. Each type has one name
  table that is checked for exhaustiveness (`severityName`
  `src/Hadolint/Rule.hs:44-49`, `labelTypeName` `:120-127`,
  `outputFormatName` `src/Hadolint/Formatter/Format.hs:47-57`); `Pretty` prints
  through it and the parser searches it over `[minBound .. maxBound]` (the
  types now derive `Enum` and `Bounded`). The aliases `none` and the empty
  label type stay as explicit clauses. `readEitherSeverity` is defined through
  `readMaybeSeverity`, so the two can no longer differ. **Not encoded:** the
  completion and help lists in `Commandline.hs`. Generating them from the
  table would add `gnu` to the completions and reorder them, which is a
  behaviour change (B9).

### I7 — A label schema entry `name:type` is parsed the same way on the command line and in the environment

- Where: `src/Hadolint/Config/Commandline.hs:283-287` (`labelParser`),
  `src/Hadolint/Config/Environment.hs:103-114` (`convertToPairs`,
  `convertToLabelSchema`).
- Upheld by: two copies of the same `breakOn ":"` / `drop 1` logic.
- If broken: `--require-label a:url` and `HADOLINT_REQUIRE_LABELS=a:url`
  mean different things.
- Status: **Encoded.** One function, `readEitherLabelSchemaEntry`
  (`src/Hadolint/Rule.hs:138-144`), is used by both `labelParser`
  (`src/Hadolint/Config/Commandline.hs:288-289`) and `labelSchemaFromText`
  (`src/Hadolint/Config/Environment.hs:103-105`).

### I8 — The declaration order of `DLSeverity` is the severity ranking

`DLErrorC < DLWarningC < DLInfoC < DLStyleC < DLIgnoreC` comes from
`deriving Ord`.

- Where: `src/Hadolint/Rule.hs:20-26`; used by `app/Main.hs:28`
  (`severity f <= cutoff`).
- Upheld by: the order of the constructors.
- If broken: `--failure-threshold` compares against the wrong ranking and the
  exit code is wrong.
- Status: **Not encoded.** `deriving Ord` on the declaration order is already
  the compiler-checked form; an explicit rank function would say the same
  thing twice. The order is also relied on by `[minBound .. maxBound]` only for
  enumeration, not for meaning.

### I9 — `DLSeverity` and `OutputFormat` are "last one wins" semigroups

`PartialConfiguration`'s `<>` merges `partialFailureThreshold` with
`a14 <> b14` on `Maybe DLSeverity`, which is only right because
`_ <> s2 = s2`.

- Where: `src/Hadolint/Rule.hs:59-61`,
  `src/Hadolint/Formatter/Format.hs:55-59`,
  `src/Hadolint/Config/Configuration.hs:167`.
- Upheld by: the instance bodies.
- If broken: the threshold from the command line no longer overrides the one
  from the config file. (The `Monoid` instances are also unlawful, see
  "Suspected bugs".)
- Status: **Encoded** where it mattered: `PartialConfiguration`'s `<>` now
  merges the threshold with `partialFailureThreshold b <|> partialFailureThreshold a`
  like every other optional setting
  (`src/Hadolint/Config/Configuration.hs:183-184`), which gives the same
  result for all four `Maybe` combinations and no longer depends on what
  `DLSeverity`'s `<>` does. The instances themselves are unchanged (they are
  exported, and B10 is not to be fixed).

### I10 — `Ord CheckFailure` compares the line only

`compare` looks at `line`; `Eq` looks at all four fields. Everything that
uses the `Ord` instance depends on that.

- Where: `src/Hadolint/Rule.hs:95-96`; users:
  `src/Hadolint/Formatter/Format.hs:101` and `app/embedded.hs:56`
  (`Seq.unstableSort`), `src/Hadolint/Rule/Shellcheck.hs:48-52`
  (`Set.fromList` of failures).
- Upheld by: the instance.
- If broken: making `Ord` agree with `Eq` reorders every report (failures on
  one line would sort by code) and changes which ShellCheck findings survive
  (see "Suspected bugs", B3).
- Status: **Not encoded.** Any change to the instance, or replacing its uses
  with `sortOn line` / a newtype, either changes output (B3, and the order of
  same-line failures out of `unstableSort`) or is a rename with no checking
  gained. Left exactly as it was.

### I11 — A `RuleCode` is free text that is expected to look like `DLnnnn` or `SCnnnn`

`RuleCode` has an `IsString` instance and a public constructor. The pragma
parser restricts the characters; the configuration does not.

- Where: `src/Hadolint/Rule.hs:74-84`, `src/Hadolint/Pragma.hs:86-89`,
  `src/Hadolint/Config/Configuration.hs:204-209` and `:239-242` (`coerce`
  from `Text`), `src/Hadolint/Config/Environment.hs:77-81`,
  `src/Hadolint/Formatter/Sarif.hs:75-77` (the `DL` prefix decides the SARIF
  language).
- Upheld by: users typing valid codes.
- If broken: `--ignore DL-3008` is accepted and silently does nothing.
- Status: **Not encoded.** A validating smart constructor would reject
  configuration that is accepted today (any text is a valid `--ignore`), and
  would change the exit code for such input.

### I12 — An ignore pragma names at least one rule

`parseIgnorePragma` and its two siblings return `Maybe [Text]`; the three
callers match `Just ignores@(_ : _)` and treat `Just []` like `Nothing`.

- Where: `src/Hadolint/Pragma.hs:27`, `:36`, `:49` (callers), `:53-60`
  (types), `:83-84` (`sepBy1`), `src/Hadolint/Rule/DL1001.hs:16-19`.
- Upheld by: `sepBy1` in `ruleList`, which never returns an empty list. The
  type does not say so, so the callers re-check.
- If broken: nothing today; the `_ : _` patterns hide whether `Just []` is
  possible, and DL1001 (which matches `Just _`) would disagree with
  `Pragma.ignored` about what a pragma is.
- Status: **Encoded.** The three parsers return `Maybe (NonEmpty Text)`
  (`src/Hadolint/Pragma.hs:58-75`); `ruleList` builds the `NonEmpty` directly
  (`:89-94`, the definition of `sepBy1` with `:|` in place of `:`). The callers
  match `Just ignores` / `Nothing` and no longer need a `_ : _` pattern or a
  catch-all.

### I13 — Pragmas are keyed by line arithmetic

A line pragma on line `n` applies to failures on line `n + 1`. A stage
pragma on line `n` is stored under `n + 1`, which must be the line of the
`FROM`; a stage's ignores apply to failures whose line is strictly greater
than the key. `stageIgnores` calls `last` on a list.

- Where: `src/Hadolint/Pragma.hs:27`, `:36-41`,
  `src/Hadolint/Process.hs:115-120`.
- Upheld by: `0 :` being consed in front of the list before `last`; the
  parser reporting an instruction at its first line; users writing the
  pragma directly above the instruction.
- If broken: removing the `0 :` makes `last` crash on any failure in a file
  without stage keys before it. The `<` and `+ 1` are behind B4 and B5.
- Status: **Partly encoded.** The list handed to `last` is now a `NonEmpty`
  (`0 :| ...`, `NonEmpty.last`, `src/Hadolint/Process.hs:117-122`), so the
  head cannot be dropped without a type error. **Not encoded:** the `+ 1` and
  `<` arithmetic. Distinct types for "line of the pragma" and "line it applies
  to" would not change what is computed, and what is computed is B4/B5.

### I14 — Every rule module is listed exactly once in `Process.failures`, and its code is its module name

- Where: `src/Hadolint/Process.hs:11-86` (imports), `:138-212` (the list),
  each `src/Hadolint/Rule/DLnnnn.hs` (`code = "DLnnnn"`), `hadolint.cabal`.
- Upheld by: convention.
- If broken: a rule that is not listed never runs, with only an unused-import
  warning; a rule listed twice reports twice; a wrong `code` makes pragmas
  and `--ignore` miss it.
- Status: **Not encoded.** It needs either Template Haskell that scans the
  module list or a registry type that each rule adds itself to; both are more
  machinery than the list they replace, and GHC already warns about an
  imported rule module that is not used. The code inside a module could be
  tied to the module name only by generating one from the other.

### I15 — Severity overrides are applied error-first, then ignores are filtered

`fixSeverity` composes the four `makeSeverity` calls so that a code present
in several override lists ends up with the most severe one, and only then
drops ignored codes and `DLIgnoreC` failures.

- Where: `src/Hadolint/Lint.hs:69-87`.
- Upheld by: the order of function composition.
- If broken: `--error X --style X` yields `style`; filtering before the
  overrides would drop the default-off rules DL1001 and DL3057 even when the
  user raised their severity.
- Status: **Not encoded.** A `Map RuleCode DLSeverity` built once would make
  the precedence explicit, but `Configuration` keeps four public lists (tests
  and the `Pretty` instance read them), so the map would be a second copy that
  must agree with the lists.

## The rule framework

### I16 — `onbuild` only unwraps instructions that it has let through

`isOnbuild` filters, `unwrapOnbuild` maps, and the second clause of
`unwrapOnbuild` is unreachable only because the two agree.

- Where: `src/Hadolint/Rule.hs:272-280`.
- Upheld by: two functions with matching patterns.
- If broken: if the filter is widened, non-`ONBUILD` instructions reach the
  wrapped rule through the fallback clause and are reported twice.
- Status: **Encoded.** `onbuild` (`src/Hadolint/Rule.hs:292-300`) is one
  step function with one pattern match on `OnBuild`: the same match that lets
  an instruction through is the one that unwraps it, and there is no fallback
  clause left.

### I17 — Rules that report at the end never touch the failure list while stepping

Seven rules use `veryCustomRule` only to collect facts and produce all their
failures in the `done` callback. Their step functions receive the whole
`State` (failures included) and must hand the failures back untouched; their
`done` callbacks must start from `failures st`, or may ignore it only because
it is known to be empty.

- Where: `src/Hadolint/Rule.hs:216-226`;
  `src/Hadolint/Rule/DL3002.hs:19-36`, `DL3009.hs:25-55` (`:46` drops
  `fails`), `DL3010.hs:21-44` (`:27` returns a fresh `emptyState`),
  `DL3049.hs:30-49`, `DL3057.hs:22-45`, `DL3060.hs:24-55` (`:48` drops
  `fails`), `DL3066.hs:21-37`.
- Upheld by: convention; each rule threads `State` by hand.
- If broken: failures are lost or duplicated. DL3010's `emptyState Empty` on
  `FROM` is that mistake in waiting: it is harmless only because the rule has
  not recorded failures yet at that point.
- Status: **Encoded.** New `deferredRule` (`src/Hadolint/Rule.hs:236-251`)
  takes a step over the rule's own facts (`Linenumber -> a -> Instruction ->
  a`) and a `done :: a -> Failures`. The step never sees the failure list, so
  it cannot drop or duplicate it. DL3002, DL3009, DL3010, DL3049, DL3057,
  DL3060 and DL3066 use it; their `State` plumbing (`st |> modify ...`,
  `State fails ...`, `failures st`) is gone. DL3010's reset on `FROM` is now
  `initial`, a value of the facts type, with the same effect (B6 is kept).

### I18 — A `customRule` step returns the failures it was given, plus its own

- Where: `src/Hadolint/Rule.hs:102-106` (`State`), `:163-181` (`addFail`,
  `modify`, `replaceWith`), `:205-209`; all rules built on `customRule`.
- Upheld by: rules only using `addFail`, `modify` and `replaceWith`. `State`
  and its constructor are exported, so a step can build a new one.
- If broken: earlier failures of that rule disappear.
- Status: **Not encoded.** It would mean a step type that returns only new
  failures (a writer) for the 30 rules on `customRule`, or hiding the `State`
  constructor, which rules and tests pattern-match on. The seven rules where
  the risk was real are covered by I17.

### I19 — The fields of a rule's accumulator exist only after the first relevant instruction

Many rules use `data Acc = Acc {...} | Empty` (or `Stage {..} | None`).
Record fields in a type with a second constructor are partial functions.

- Where: used as functions in `src/Hadolint/Rule/DL3059.hs:28-30`
  (`flags (state st)`, `count (state st)`) and
  `src/Hadolint/Rule/Shellcheck.hs:46` (`opts s`). Declared also in
  `DL3009.hs:10-18`, `DL3010.hs:13-18`, `DL3022.hs:9-12`, `DL3033.hs:13-20`,
  `DL3041.hs:12-20`, `DL3042.hs:18-25`, `DL3045.hs:14-24`,
  `DL3060.hs:10-17`, `DL3066.hs:11-18`.
- Upheld by: the order of guards (DL3059 tests `state st == Empty` first) and
  of clauses (`getFailures line args Empty` comes first in Shellcheck).
- If broken: `No match in record selector flags` at run time.
- Status: **Encoded.** No rule state has a field that exists in only some
  constructors any more, and `-Wpartial-fields` is now on for the library
  (`hadolint.cabal:142`), so GHC reports any new one. Two forms were used:
  
  - Where "nothing seen yet" behaved exactly like a particular starting value,
    `Empty` is removed and that value is the initial state: DL3009
    (`initial = Acc emptyImage True mempty mempty`), DL3010 (two empty sets),
    DL3022 (`Acc 0 Set.empty`), DL3060 (`Acc scratch mempty mempty`), DL3066
    (`Acc 0 Map.empty Set.empty`), DL3042 and DL3045 (`Acc None Map.empty`; a
    stage missing from the map already meant `False` to both readers). The
    duplicate `... Empty = ...` clauses went with it. `Stage {stage :: Text} |
    None` became `Stage Text | None`.
  - Where the first instruction is treated differently from later ones, the
    state is `Maybe Acc` with a single-constructor record, and the transition
    functions have type `... -> Maybe Acc -> Acc`, which also says that the
    rule never goes back to "nothing seen": DL3033, DL3041, Shellcheck. DL3059
    became `Maybe PreviousRun`, and its guards that called `flags` and `count`
    on a possibly-`Empty` state are one `case` on that `Maybe`.

### I20 — The current stage index is always a key of the per-stage map

- Where: `src/Hadolint/Rule/Shellcheck.hs:128`, `:158`, `:188`
  (`Map.update ... stageIdx stageOpts`), `src/Hadolint/Rule/DL3033.hs:124`
  and `DL3041.hs:156` (`Map.adjust stageEnvs stageIdx envs`).
- Upheld by: every constructor site inserting `stageIdx` into the map in the
  same expression.
- If broken: `Map.update`/`Map.adjust` do nothing, silently; a stage built
  `FROM` an earlier one then inherits stale shell options or env vars.
- Status: **Not encoded.** The fix is to keep the current stage's value
  outside the map (a "current plus finished stages" pair), which changes how
  `newStage` looks stages up in DL3033, DL3041 and Shellcheck. That is a
  rewrite of the stage tracking in three rules, with B8 nearby, for an
  invariant that holds at every construction site today.

### I21 — The instruction DL3023 remembers is always a `FROM`

The state is `Maybe (Instruction args)`, and `aliasMustBe` returns `True`
for anything that is not a `FROM`.

- Where: `src/Hadolint/Rule/DL3023.hs:13-15`, `src/Hadolint/Rule.hs:237-242`.
- Upheld by: the only `replaceWith` being in the `From` clause.
- If broken: the rule passes silently.
- Status: **Encoded.** DL3023 keeps a `Maybe BaseImage`
  (`src/Hadolint/Rule/DL3023.hs:13-15`) and `aliasMustBe` takes a `BaseImage`
  (`src/Hadolint/Rule.hs:259-263`), so there is no "not a FROM" case.

### I22 — DL4001 stores "curl" as 0 and "wget" as 1 in an `IntSet`

- Where: `src/Hadolint/Rule/DL4001.hs:18-22`, `:30-37`.
- Upheld by: one `if` that produces the numbers; the size test `>= 2` assumes
  exactly two possible values.
- If broken: a third tool, or a typo in the numbers, changes what "both"
  means.
- Status: **Encoded.** `data Downloader = Curl | Wget` and a
  `Set Downloader` (`src/Hadolint/Rule/DL4001.hs:9-11,34-44`) replace the
  `IntSet` of 0 and 1.

### I23 — `fromJust` in DL3042 is guarded by `isJust`

- Where: `src/Hadolint/Rule/DL3042.hs:116-121`.
- Upheld by: `&&` evaluating left to right, after an `isNothing` guard on the
  same lookup.
- If broken: `Maybe.fromJust: Nothing`.
- Status: **Encoded.** `pipNoCacheDirSet` is a `case` on the lookup
  (`src/Hadolint/Rule/DL3042.hs:101-105`); `fromJust`, `isJust` and `isNothing` are
  gone.

### I24 — Partial `Text` and list functions are guarded by an earlier test

- Where: `src/Hadolint/Shell.hs:122` (`last . Text.splitOn "/"`, safe because
  `splitOn` never returns `[]`), `:272` (`Text.tail arg` after
  `"-" isPrefixOf arg`); `src/Hadolint/Rule/DL3000.hs:24`
  (`Text.index path 0`, `Text.index path 1`) and
  `src/Hadolint/Rule/DL3021.hs:22` (`Text.last . dropQuotes` after
  `not (Text.null t)`), which are **not** safe: B1, B2.
- Upheld by: a guard on the line above, or a library guarantee.
- If broken: hadolint crashes.
- Status: **Encoded** for the two safe sites in `src/Hadolint/Shell.hs`:
  `shellBasename = Text.takeWhileEnd (/= '/')` (`:122`, same result for every
  input, no `last`), and the short-flag case binds the rest of the argument
  with `Just short <- Text.stripPrefix "-" arg` (`:272`) instead of
  `Text.tail`. **Not encoded:** DL3000 and DL3021. Making them total is the
  bug fix for B1 and B2.

### I25 — Rules that look at `RUN` are combined as `r <> onbuild r`

- Where: `rule = dlNNNN <> onbuild dlNNNN` in about 30 rule modules;
  `src/Hadolint/Rule.hs:272-280`.
- Upheld by: convention. Not all `RUN` rules follow it (DL3003, DL3059,
  DL4006, DL3010 do not).
- If broken: the rule does not see `ONBUILD RUN ...`.
- Status: **Not encoded.** Whether a rule should look inside `ONBUILD` is a
  per-rule decision and changing any of them changes results. A helper such as
  `withOnbuild r = r <> onbuild r` would shorten the modules but check
  nothing.

### I26 — Logic that exists in two rule modules must stay the same

- Where: `DL3033.hs` and `DL3041.hs` (stage/env/arg tracking, about 120
  lines each, differing only in `yum`/`dnf`); `Stage` and `rememberStage` in
  `DL3042.hs:18-25,81-107` and `DL3045.hs:14-24,43-74`; the placeholder base
  image `emptyImage` (`DL3009.hs:106-107`) and `scratch` (`DL3060.hs:83-92`);
  `stripInstallPrefix` in `DL3013.hs`, `DL3016.hs`, `DL3068.hs`;
  `isWindowsAbsolute` in `DL3000.hs:22-25` and `DL3045.hs:83-88`.
- Upheld by: copy and paste.
- If broken: the copies drift. `isWindowsAbsolute` already has: the DL3045
  copy is total, the DL3000 copy crashes (B1).
- Status: **Not encoded.** Sharing the code means new shared modules and, for
  DL3033/DL3041 and DL3042/DL3045, deciding which copy is right where they
  differ; `isWindowsAbsolute` cannot be shared without fixing B1. Listed so
  the copies are known.

## Shell parsing

### I27 — A flag and its argument are linked by a shared token id; "no value" is `maxBound`

`CmdPart.partId` is the ShellCheck token id. `flags` are derived from
`arguments` and point back at them by id. `getValueId` returns
`maxBound :: Int` when no argument follows the flag.

- Where: `src/Hadolint/Shell.hs:38-48`, `:265-279`, `:292-311`.
- Upheld by: `Command` values being built only by `parseShell` (the
  constructor is exported; `test/Hadolint/ShellSpec.hs` only uses
  `parseShell`). The sentinel works because no token has id `maxBound`.
- If broken: `dropFlagArg`/`getFlagArg` drop or return the wrong argument.
- Status: **Partly encoded.** `getValueId` returns `Maybe Int`
  (`src/Hadolint/Shell.hs:310-316`) instead of the `maxBound` sentinel, and
  its two callers skip the `Nothing`. **Not encoded:** the link between
  `flags` and `arguments` (it would need `Command` to be abstract with a smart
  constructor; the fields are read directly in a dozen rules).

### I28 — `ParsedShell.presentCommands` is derived from `parsed`, which is the parse of `original`

- Where: `src/Hadolint/Shell.hs:51-55`, `:139-158`.
- Upheld by: `parseShell` being the only place that builds a `ParsedShell`.
  The constructor is exported.
- If broken: rules that read `presentCommands` and rules that read `original`
  (DL3042, DL4006, Shellcheck) disagree about the same `RUN`.
- Status: **Not encoded.** Same reason as I27: `ParsedShell`'s fields are
  pattern-matched in rules (`Shell.ParsedShell orig _ _` in DL4006) and hiding
  the constructor would mean accessor functions throughout for a value that
  has one producer.

## Formatters

### I29 — `--file-path-in-report` replaces the file name only when it is present

Four formatters test `null filePathInReport` and then call a helper that has
a second, unreachable, `Nothing -> ""` case.

- Where: `src/Hadolint/Formatter/Checkstyle.hs:77,104-106`,
  `Codeclimate.hs:102,153-158`, `SonarQube.hs:84,108-113`, `JUnit.hs:97`.
- Upheld by: the `if` in front of the helper.
- If broken: calling the helper without the `if` reports an empty file name.
- Status: **Encoded.** Each of the four formatters picks the name with
  `maybe fileName Text.pack filePathInReport`; the `getFilePath`/`toText`
  helpers and their unreachable `Nothing` cases are deleted
  (`Checkstyle.hs:77`, `Codeclimate.hs:102`, `SonarQube.hs:84`,
  `JUnit.hs:96`).

### I30 — Outputs and formats are paired by position, and there is always at least one pair

`zipWithDef` pads the shorter list with `-` (stdout) or `tty`.

- Where: `src/Hadolint/Formatter.hs:54-68`.
- Upheld by: seven clauses in a fixed order (the two-singleton clauses are
  special cases of the general ones).
- If broken: with zero pairs hadolint prints nothing and still sets the exit
  code.
- Status: **Not encoded.** Returning a `NonEmpty` would be easy, but the only
  consumer is `mapM_`, which does not care; the clause order is what defines
  the pairing and any restructuring risks the output order.

### I31 — Some formats always exit 0

- Where: `app/Main.hs:36-41`.
- Upheld by: the order of the guards in `exitProgram`: `noFail`, then
  `codeclimate`, then `codacy`, before failures are looked at.
- If broken: CI integrations that expect exit 0 from those formats fail.
- Status: **Not encoded.** This is a policy table, not a data invariant; a
  "never fails" flag per format would move the two guards into `OutputFormat`
  without making them any more checked.

## Suspected bugs

Not fixed. Each was checked against the unmodified binary.

### B1 — DL3000 crashes on a one-character relative `WORKDIR`

`isWindowsAbsolute` (`src/Hadolint/Rule/DL3000.hs:22-25`) calls
`Text.index path 1` (and `Text.index path 0`) without checking the length.

```dockerfile
FROM debian:11
WORKDIR a
```

`hadolint: Data.Text.Internal.Fusion.Common.index: Index too large`, exit 1.
`WORKDIR ""` crashes the same way at index 0.

### B2 — DL3021 crashes on an empty quoted `COPY` destination

`endsWithSlash` (`src/Hadolint/Rule/DL3021.hs:20-22`) tests `Text.null t` on
the raw text and then takes `Text.last` of the text with quotes dropped.

```dockerfile
FROM debian:11
COPY a b ""
```

`hadolint: Data.Text.last: empty input`, exit 1.

### B3 — At most one ShellCheck finding is reported per `RUN`

`src/Hadolint/Rule/Shellcheck.hs:48-52` puts the findings of one `RUN` into a
`Set CheckFailure`. `Ord CheckFailure` compares the line only (I10), and all
of them have the same line, so the set keeps one.

```dockerfile
FROM debian:11
RUN echo $foo; cd /x; ls `pwd`
```

Reports only `SC2006`; `SC2086` and `SC2164` are dropped (`RUN cd /x` alone
does report `SC2164`).

### B4 — A stage ignore pragma does not cover its own `FROM` line

`stageIgnores` (`src/Hadolint/Process.hs:115-120`) looks for keys strictly
below the failing line, and the stage is keyed by the `FROM` line.

```dockerfile
# hadolint stage ignore=DL3006
FROM debian
```

Still reports `DL3006` on line 2.

### B5 — A stage ignore pragma is lost unless it is on the line directly above `FROM`

`src/Hadolint/Pragma.hs:36-41` stores the pragma under `line + 1`; a `FROM`
on any other line then inserts an empty set under its own line, which wins.

```dockerfile
# hadolint stage ignore=DL3003
# a comment
FROM debian:11
RUN cd /tmp
```

Still reports `DL3003` on line 4.

### B6 — DL3010 forgets its findings at the next `FROM`

`src/Hadolint/Rule/DL3010.hs:27` resets the whole state on `FROM`, but the
failures are only produced at the end of the file.

```dockerfile
FROM debian:11
COPY foo.tar /
RUN tar -xf foo.tar
FROM debian:11
RUN true
```

Reports nothing; without the last two lines it reports `DL3010` on line 2.

### B7 — DL3046 ignores `useradd --uid`

`src/Hadolint/Rule/DL3046.hs:27-28`: `hasUFlag` accepts `u` and `uid`, but
`hasLongUID` only reads the argument of `u`.

```dockerfile
FROM debian:11
RUN useradd --uid 1234567 foo
```

Reports nothing; with `-u` it reports `DL3046`.

### B8 — `# hadolint shell=` is global only if it is the very first thing the ShellCheck rule sees

`shellPragma` (`src/Hadolint/Rule/Shellcheck.hs:162-191`) sets the default
for all stages only in the `Empty` state. After an `ARG` the state is no
longer `Empty`, so the pragma applies up to the next `FROM` only.

```dockerfile
ARG X=1
# hadolint shell=pwsh
FROM debian:11
RUN Get-Foo |
```

ShellCheck runs (`SC1072`); with the first two lines swapped it does not.

### B9 — Shell completion for `--format` does not offer `gnu`

`src/Hadolint/Config/Commandline.hs:155-165`: the `completeWith` list has
nine of the ten formats (see I6). The help text on `:150-153` does list it.

### B10 — The `Monoid` instances of `DLSeverity` and `OutputFormat` break the identity law

`src/Hadolint/Rule.hs:59-61`, `src/Hadolint/Formatter/Format.hs:55-59`:
`x <> mempty` is `mempty`, not `x`. `PartialConfiguration`'s `mempty` uses
`Nothing` for the threshold, so the CLI is not affected today; any
`mconcat`/`foldMap` over these types would be.

### B11 — `HADOLINT_FORMAT` drops unknown formats without a message

`src/Hadolint/Config/Environment.hs:57-68`: `HADOLINT_FORMAT=jsno` is
silently ignored and output falls back to `tty`, while `-f jsno` is a usage
error. The same holds for `HADOLINT_FAILURE_THRESHOLD` (`:116-119`) and
`HADOLINT_REQUIRE_LABELS` (`:103-104`).
