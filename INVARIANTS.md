# Invariants in hadolint

This file lists the properties that the code under `src/` and `app/` relies on
for correctness but that the compiler does not check. Line numbers refer to the
code **before** any change was made. Each entry ends with a **Status**: either
*Encoded* (what now makes the compiler check it) or *Not encoded* (and why).

Each entry has: the invariant, where it lives, how it is upheld today, and what
goes wrong if it is broken. Suspected bugs found while reading are listed
separately at the end. They are not fixed.

---

## Rules and rule codes

### I1. Each rule module is registered once, under its own code
**Invariant.** Every module `Hadolint.Rule.DLxxxx` defines `code = "DLxxxx"`,
matching its module name. It is listed in `hadolint.cabal`, imported in
`Process.hs`, and added once to the `failures` combinator.

**Where.** `src/Hadolint/Process.hs:12-84` (imports), `src/Hadolint/Process.hs:138-212`
(`failures`), the `code = ...` binding in each `src/Hadolint/Rule/DL*.hs`, and
`hadolint.cabal` `exposed-modules`.

**Upheld by.** Convention and review. All 72 modules agree today. GHC's
`-Wunused-imports` warns, but does not fail the build, if a module is imported
and never added to `failures`.

**If broken.** If a module is left out, its rule silently never runs. If a code
is wrong or duplicated, findings appear under the wrong code. Pragmas, `--ignore`
and severity overrides then act on the wrong rule.

**Status.** **Not encoded.** Checking that the code literal matches the module name, or that every module is registered, would need Template Haskell or a generated registry. That would make adding a rule harder than the one-line convention it replaces. All 72 modules were checked by script and agree.

### I2. Rule codes have the form `DLnnnn` or `SCnnnn`
**Invariant.** A `RuleCode` is `DL` or `SC` followed by digits.

**Where.** `src/Hadolint/Pragma.hs:88` (the pragma parser accepts only the
characters `DLSC0123456789`), `src/Hadolint/Formatter/Sarif.hs:74-76` (uses
the `DL` prefix to pick `dockerfile` or `sh` as the source language),
`src/Hadolint/Rule/Shellcheck.hs:198` (builds `"SC" ++ show code`), and the
`IsString RuleCode` literals in every rule.

**Upheld by.** Convention. `RuleCode` is a bare newtype over `Text`.
Configuration code (`Configuration.hs:204,239-242`, `Environment.hs:77-81`,
`Commandline.hs:168-212`) coerces any user text into a `RuleCode`.

**If broken.** A rule whose code uses other characters can't be ignored with
a pragma. In SARIF, a non-`DL` rule is labelled as `sh`.

**Status.** **Not encoded.** Codes from the config file, environment and CLI must be accepted verbatim (unknown codes are silently harmless today), so a validating smart constructor would either change behaviour or be bypassed everywhere that matters.

### I3. `Ord CheckFailure` compares only the line number
**Invariant.** `compare` on `CheckFailure` looks only at `line`. Two failures
with different codes or messages on the same line compare `EQ`, but derived
`Eq` says they are different. Some code relies on this ordering.

**Where.** `src/Hadolint/Rule.hs:95-96` (the instance),
`src/Hadolint/Formatter/Format.hs:101` (`Seq.unstableSort` orders the report by
line), `app/embedded.hs:56` (same sort), `src/Hadolint/Rule/Shellcheck.hs:48-51`
(`Set.fromList` of failures).

**Upheld by.** The hand-written instance.

**If broken.** Making `Ord` consistent with `Eq` would change the order of
findings on a line, and would change how many ShellCheck findings survive the
`Set` (see suspected bug B3). As it stands, putting failures in a `Set` or
`Map` silently merges unrelated findings.

**Status.** **Not encoded.** Making `Ord` agree with `Eq` would change report order and the number of ShellCheck findings (B3), which the task forbids. The instance now has a comment saying it is coarser than `Eq` and naming the two places that depend on it (`src/Hadolint/Rule.hs`).

### I4. `DLSeverity` constructors go from most to least severe
**Invariant.** The declaration order `DLErrorC < DLWarningC < DLInfoC <
DLStyleC < DLIgnoreC` is the severity order. The failure threshold uses it.

**Where.** `src/Hadolint/Rule.hs:20-26` (`deriving Ord`), `app/Main.hs:28`
(`Rule.severity f <= cutoff`).

**Upheld by.** The declaration order and `deriving (Ord)`.

**If broken.** Reordering the constructors silently changes which runs exit
non-zero for a given `--failure-threshold`.

**Status.** **Not encoded.** There is no lighter type-level way to say "declaration order is severity order" than the derived `Ord` itself. A comment on the declaration now states that the order matters, and why (`src/Hadolint/Rule.hs`).

### I5. Severity names are the same in every parser and printer
**Invariant.** The words `error`, `warning`, `info`, `style`, `ignore` (plus the
alias `none`) mean the same severities everywhere.

**Where.** `src/Hadolint/Rule.hs:41-48` (`readEitherSeverity`),
`src/Hadolint/Rule.hs:50-57` (`readMaybeSeverity`, a hand-written copy of the
same table), `src/Hadolint/Rule.hs:66-71` (`Pretty`),
`src/Hadolint/Formatter/Format.hs:103-110` (`severityText`, a fourth copy that
maps `DLIgnoreC` to `""`), `src/Hadolint/Config/Commandline.hs:256-274` (help
text and completion list), `contrib/hadolint.json`.

**Upheld by.** Keeping the copies the same by hand.

**If broken.** The config file, the command line and the environment would
accept different spellings. A threshold set in one place could not be set in
another, or `-V` would print a name that can't be read back.

**Status.** **Encoded.** `DLSeverity` derives `Enum, Bounded`. A new total function `severityName` (`src/Hadolint/Rule.hs`) is the only table of names. `readMaybeSeverity` is derived from it by searching `[minBound .. maxBound]`, plus the `none` alias. `readEitherSeverity` is defined via `readMaybeSeverity`, with the same error text. `Pretty DLSeverity` is `pretty . severityName`, and `Format.severityText` uses `severityName` for everything except `DLIgnoreC`. `-Wincomplete-patterns` covers `severityName`, so a new constructor can't be left without a name. The CLI completion/help strings and `contrib/hadolint.json` are still hand-written. They match today, and generating them is not worth it for a five-value enum.

### I6. Output format names: the parser and the printer agree
**Invariant.** `readMaybeOutputFormat` and `Pretty OutputFormat` are inverses.
Every constructor has exactly one name.

**Where.** `src/Hadolint/Formatter/Format.hs:43-53` (`Pretty`),
`src/Hadolint/Formatter/Format.hs:77-88` (`readMaybeOutputFormat`), plus the
help text and completion list in `src/Hadolint/Config/Commandline.hs:145-166`.

**Upheld by.** Two hand-written tables kept the same by hand.

**If broken.** If a new format is added to the type and `Pretty` but not the
parser, it can't be selected from the CLI, config file or `HADOLINT_FORMAT`.
`-V` would print a name that doesn't parse.

**Status.** **Encoded.** `OutputFormat` derives `Enum, Bounded`. New total `outputFormatName` (`src/Hadolint/Formatter/Format.hs`, exported). `Pretty` and `readMaybeOutputFormat` are derived from it, so the two are inverses by construction. The completion list in `Commandline.hs` was deliberately *not* generated from it: that would add `gnu` and change shell completion output (bug B10).

### I7. Label type names: the parser and the printer agree, and `""` means `text`
**Invariant.** `readEitherLabelType` and `Pretty LabelType` are inverses. In
addition, the empty string parses as `RawText`. The label-schema parsers rely on
this: they split on `:` and `drop 1`, so a bare `name` with no `:type` yields
`""`.

**Where.** `src/Hadolint/Rule.hs:121-130`, `src/Hadolint/Rule.hs:142-149`,
`src/Hadolint/Config/Commandline.hs:283-287`,
`src/Hadolint/Config/Environment.hs:103-114`.

**Upheld by.** Two hand-written tables.

**If broken.** A new label type would not be selectable. Without the `""`
alias, `--require-label maintainer` with no type would become an error.

**Status.** **Encoded.** Same pattern: `LabelType` derives `Enum, Bounded`, new total `labelTypeName` (`src/Hadolint/Rule.hs`, exported), `Pretty` and `readEitherLabelType` derived from it. The `""` alias is kept as an explicit first clause, with a comment explaining who relies on it.

### I8. `mempty` is an identity for `DLSeverity` and `OutputFormat`
**Invariant.** The `Monoid` laws: `x <> mempty == x`.

**Where.** `src/Hadolint/Rule.hs:59-61`, `src/Hadolint/Formatter/Format.hs:55-59`.

**Upheld by.** Nothing. Both `Semigroup`s are "last wins" (`_ <> b = b`), so
`x <> mempty == mempty`, and the right identity law fails. Nothing in the
repository uses either `mempty` today. `PartialConfiguration` only needs
`Semigroup DLSeverity`, through `Maybe`.

**If broken.** Any generic code (`mconcat`, `foldMap`, `Maybe`'s `Monoid`,
`fold` on an empty structure) that relies on the law gets wrong results.
`mconcat [DLErrorC]` is `DLIgnoreC`.

**Status.** **Encoded.** The two lawless `Monoid` instances were removed (`src/Hadolint/Rule.hs`, `src/Hadolint/Formatter/Format.hs`). The `Semigroup`s ("last wins", which is lawful) stay, with a comment explaining why there is no `Monoid`. Nothing used `mempty` at these types, so the build and tests needed no change. Code that tries to now fails to compile.

---

## Configuration

### I9. Field order of `PartialConfiguration` / `Configuration` at the positional construction sites
**Invariant.** Each record has 14 fields. Several sites build them by position,
and all of them must use the field declaration order. Five fields are
`Maybe Bool` and five are `[RuleCode]`, so swapping two of them still
type-checks.

**Where.**
- `src/Hadolint/Config/Configuration.hs:44-60` (`Default Configuration`)
- `src/Hadolint/Config/Configuration.hs:62-79` (`applyPartialConfiguration`)
- `src/Hadolint/Config/Configuration.hs:150-167` (`Semigroup`, `a1..a14`/`b1..b14`)
- `src/Hadolint/Config/Configuration.hs:169-185` (`Monoid`)
- `src/Hadolint/Config/Commandline.hs:97-112` (`parseConfiguration`, applicative)
- `src/Hadolint/Config/Environment.hs:18-34` (`getConfigFromEnvironment`, applicative)

**Upheld by.** Matching the order by hand.

**If broken.** Options silently land in the wrong field. For example,
`--error DL3000` could become an ignore, or `HADOLINT_NOFAIL` could set
`noColor`.

**Status.** **Encoded.** Every one of the six sites now builds the record by field name: `Default Configuration`, `applyPartialConfiguration`, the `Semigroup`/`Monoid` instances (and those of `OverrideConfig`), `getConfigFromEnvironment` (a `do` block in `IO`), and `parseConfiguration`. The last one uses `ApplicativeDo` in `Commandline.hs`, because optparse's `Parser` is not a monad. The statements are independent, so it desugars to the same `<$>`/`<*>` chain in the same order. `--help` and completion output were checked byte-for-byte. The three modules have `{-# OPTIONS_GHC -Werror=missing-fields #-}`, so leaving out a field is a compile error. Putting a value in the wrong field now means writing the wrong field *name*.

### I10. Configuration precedence: command line > config file > environment
**Invariant.** For scalar options the later source wins. Lists and sets are
concatenated (unioned). `Map` fields are combined left-biased.

**Where.** `app/Main.hs:72-75` (`fromEnvironment <> fromConfigfile <> fromCommandline`),
`src/Hadolint/Config/Configuration.hs:150-167` (`b <|> a` for `Maybe` fields,
`a <> b` for collections).

**Upheld by.** The order of the three-way `<>` in `Main` together with the
direction of each field's combinator in the `Semigroup` instance.

**If broken.** Flipping either one inverts the precedence. See B6 and B7 for
places where the current semantics already disagree with what users are told.

**Status.** **Not encoded.** The precedence is a design decision spread between `Main` and the `Semigroup`. Changing its representation (e.g. `Last`/`First` newtypes per field) would ripple into the public `PartialConfiguration` type and the tests, for little gain. The record-syntax `Semigroup` (I9) now names each field next to its combinator, with a doc comment, which makes the direction easy to review. The inconsistencies B5–B7 are left as they are.

### I11. Boolean command-line options have no default
**Invariant.** Each boolean CLI option is `optional (flag' True ...)`, so that
"not given" is `Nothing` and does not override the environment or config file.

**Where.** `src/Hadolint/Config/Commandline.hs:114-143,238-254` (the comment
at 114-118 states this).

**Upheld by.** A comment.

**If broken.** Using `switch` would produce `Just False` when the flag is
absent, which would override `no-fail: true` from the config file or
environment.

**Status.** **Not encoded (already mostly enforced).** The `PartialConfiguration` fields are `Maybe Bool`, so a plain `switch :: Parser Bool` already fails to type-check. Only the deliberate `Just <$> switch` could get past, and the existing comment covers that.

---

## Program flow

### I12. `runLint` is only called with at least one Dockerfile
**Invariant.** `NonEmpty.fromList (dockerfiles cmd)` in `runLint` is safe only
because `execute` matches `dockerfiles = []` in an earlier clause.

**Where.** `app/Main.hs:48`, `app/Main.hs:55-60`.

**Upheld by.** The order of the pattern clauses in `execute`.

**If broken.** If the clauses are reordered, or `runLint` is called from
elsewhere, `hadolint` with no files crashes with `NonEmpty.fromList: empty list`
instead of printing "Please provide a Dockerfile".

**Status.** **Encoded.** `execute` now matches on `NonEmpty.nonEmpty (dockerfiles cmd)` and passes the `NonEmpty FilePath` to `runLint`, which takes it as a parameter (`app/Main.hs`). `NonEmpty.fromList` is gone from `Main`, and clause order no longer matters.

### I13. `lint` returns exactly one result per input file
**Invariant.** `lintIO` wraps the list returned by `lint` in
`NonEmpty.fromList`. This is safe only because `lint` maps over its input
without filtering, and that input came from a `NonEmpty`.

**Where.** `src/Hadolint/Lint.hs:28-34`, `src/Hadolint/Lint.hs:44-57`.

**Upheld by.** `lint` happens to be a `fmap`.

**If broken.** If `lint` ever drops entries (e.g. to skip unreadable files),
`lintIO` crashes.

**Status.** **Encoded.** `lint` is now `Traversable t => Configuration -> t (Text, Either Error Dockerfile) -> t Result` (`src/Hadolint/Lint.hs`). The type guarantees one result per input in the same shape. `lintIO` traverses the `NonEmpty` directly, so `NonEmpty.fromList` is gone. The parallel strategy changed from `parList rseq` to `parTraversable rseq`, and in `parallel-3.2.2.0`, `parList` is *defined* as `parTraversable`, so evaluation is identical. Existing list callers still type-check.

### I14. `stageIgnores` takes `last` of a list that always starts with `0`
**Invariant.** `last ls` is safe because `ls = 0 : [...]`.

**Where.** `src/Hadolint/Process.hs:115-120`.

**Upheld by.** The literal `0 :` prefix.

**If broken.** Without the prefix, `last` on an empty list crashes for every
line before the first `FROM` or stage pragma.

**Status.** **Encoded.** `stageIgnores` now uses `IntMap.lookupLT line` (largest key below the line), which is total, instead of `last (0 : keys below line)` (`src/Hadolint/Process.hs`). The two agree on every Dockerfile: the `0` sentinel only mattered when no key was below the line, and `0` is never a key because line numbers start at 1.

### I15. Pragma maps are keyed by the line the pragma applies to
**Invariant.** `# hadolint ignore=` on line *L* applies to line *L+1* only.
`# hadolint stage ignore=` on line *L* is stored at *L+1*, and every `FROM`
line *F* gets a key (empty if no pragma), so "largest key < line" finds the
current stage. Line numbers are ≥ 1.

**Where.** `src/Hadolint/Pragma.hs:22-51`, `src/Hadolint/Process.hs:97-120`.

**Upheld by.** The folds in `Pragma.hs`, which insert at `line + 1`, and
`Map.insert line mempty` for each `FROM`.

**If broken.** Ignores leak into neighbouring lines or stages, or stop
applying.

**Status.** **Not encoded.** The keying scheme is the pragma semantics themselves. A newtype for "line a pragma applies to" would only rename `line + 1`. A comment in `Process.stageIgnores` now points to where the per-`FROM` entries come from.

### I16. Reported failures never have severity `DLIgnoreC`
**Invariant.** After `Lint.fixSeverity`, no `CheckFailure` has `DLIgnoreC`.
The formatters rely on this. Their `_ -> ""` branches are only reachable for
`DLIgnoreC`.

**Where.** `src/Hadolint/Lint.hs:65-87` (filter), `src/Hadolint/Formatter/Format.hs:110`,
`src/Hadolint/Formatter/Codeclimate.hs:111`, `src/Hadolint/Formatter/TTY.hs:56`,
`src/Hadolint/Formatter/Sarif.hs:163`, `src/Hadolint/Formatter/SonarQube.hs:106`.

**Upheld by.** The `severity /= DLIgnoreC` filter in `fixSeverity`.
`Hadolint.Process.run` is also exported and does *not* filter.

**If broken.** Rules whose default is `DLIgnoreC` (DL1001, DL3057) would show
up in reports with an empty severity, `"level": ""`.

**Status.** **Not encoded.** A separate "reportable severity" type would change the public `CheckFailure` type, every formatter and the tests, and `Process.run` is public and legitimately returns `DLIgnoreC` failures. `Format.severityText` now handles `DLIgnoreC` explicitly instead of with a wildcard, with a comment saying why it shows as empty.

### I17. A `Result` holds either parse errors or check failures, never both
**Invariant.** `errors` has at most one element, and if it is non-empty then
`checks` is empty.

**Where.** `src/Hadolint/Formatter/Format.hs:91-101` (`Result`, `toResult`),
`app/embedded.hs:49-56`, `app/Main.hs:25-29` (`noFailure`).

**Upheld by.** `toResult` and `embedded.hs` are the only producers. `Result`
is exported with its constructor, and the tests build it directly.

**If broken.** Formatters would print both kinds. `noFailure` already treats
"any error" as failure, so exit codes would stay correct.

**Status.** **Not encoded.** `Result` is public API, built positionally by the tests and consumed by all ten formatters. Turning it into a sum type is a larger API change than the task warrants, and nothing depends on the invariant for correctness (exit codes are already right either way).

### I18. The embedded (WASM) build reports exactly what `hadolint -f json` reports
**Invariant.** `embedded.hs`'s `doLint` must build the same `Result` that
`Format.toResult` builds: singleton error, or sorted failures.

**Where.** `app/embedded.hs:49-56`, a hand copy of
`src/Hadolint/Formatter/Format.hs:97-101`.

**Upheld by.** Copy and paste. The module only builds for `wasm32`, so the
normal CI build does not type-check it.

**If broken.** The online linter shows different results (order or content)
from the CLI.

**Status.** **Encoded.** `embedded.hs`'s `doLint` is now `Format.toResult file (Hadolint.analyze def <$> res)`, so the WASM build reuses the CLI's code path instead of a copy. Because this module only builds for `wasm32`, the new `doLint` was type-checked separately against the built library (`ghc -fno-code`).

### I19. Parse errors are reported under the code `DL1000`
**Invariant.** Every formatter reports a parse error with the same code.

**Where.** `src/Hadolint/Formatter/Json.hs:46`, `Codacy.hs:33`,
`Codeclimate.hs:83`, `JUnit.hs:108`, `Sarif.hs:79`, `SonarQube.hs:58`.

**Upheld by.** Six copies of the string literal `"DL1000"`.

**If broken.** Formats disagree about the code. Tools that ignore `DL1000`
would stop matching.

**Status.** **Encoded.** New `Format.parseErrorCode :: RuleCode` (`"DL1000"`), exported. All six formatters use `unRuleCode parseErrorCode`. The output text is unchanged.

---

## Rule framework

### I20. A rule's step never discards failures already recorded
**Invariant.** `State a` holds both the accumulated `failures` and the rule's
private state. Step functions and `veryCustomRule` "done" callbacks must keep
the failures already in it.

**Where.**
- `src/Hadolint/Rule/DL3010.hs:27`: `check _ _ (From _) = emptyState Empty`
  replaces the whole `State`, failures included.
- `src/Hadolint/Rule/DL3009.hs:46` and `src/Hadolint/Rule/DL3060.hs:48`:
  `markFailures (State _ Acc {..}) = ...` drops the accumulated `fails`.

**Upheld by.** The rules involved never call `addFail` in their step, so the
dropped sequence is always empty.

**If broken.** If any of these rules starts reporting failures from its step,
they silently disappear.

**Status.** **Encoded.** `State` is now abstract (`src/Hadolint/Rule.hs`). The constructor (`MkState`) is not exported. Rules get a read-only pattern synonym `State fails st` (so existing patterns such as `st@(State _ NoCmd)` still work) and the accessors `failures`/`state`, and can change a state only through `addFail`, `modify` and `replaceWith`. None of these can remove a failure. `emptyState`/`simpleState` are no longer exported. `customRule`/`veryCustomRule` now take the initial *rule* state (`a`, not `State a`) and build the `State` themselves. `veryCustomRule`'s done callback now has type `a -> Failures` and its result is *appended* to the step's failures by the framework, so a callback can't drop them. Consequences: DL3010's reset became `replaceWith Empty`, and the seven done callbacks (DL3002, DL3009, DL3010, DL3049, DL3057, DL3060, DL3066) now return only their extra failures, in the same order and built with the same `Set`/`Map` folds. `Hadolint.Rule` now has an explicit export list.

### I21. `onbuild` only ever unwraps `OnBuild` instructions
**Invariant.** `unwrapOnbuild`'s fallback clause `inst -> inst` is unreachable
because `Foldl.prefilter isOnbuild` runs first. The two functions must agree on
what counts as `ONBUILD`.

**Where.** `src/Hadolint/Rule.hs:272-280`.

**Upheld by.** Composition order of `prefilter` and `premap`.

**If broken.** If the filter and the unwrapper diverge, the ONBUILD variant of
a rule would also see ordinary instructions and every finding would be
reported twice.

**Status.** **Encoded.** `onbuild` is now one step function that pattern-matches `OnBuild i` and otherwise leaves the accumulator alone (`src/Hadolint/Rule.hs`). There is no separate filter and unwrapper to keep in sync, and no unreachable clause.

### I22. Partial record selectors on accumulators are only used after ruling out `Empty`
**Invariant.** Many rules use `data Acc = Acc { ... } | Empty`, so each field
selector is partial. Where a selector is used, the code ensures first that the
value is not `Empty`.

**Where.**
- `src/Hadolint/Rule/DL3059.hs:26-31`: `flags (state st)` and `count (state st)`
  are safe only because the first guard checks `state st == Empty`.
- `src/Hadolint/Rule/Shellcheck.hs:45-46`: `opts s` is safe only because the
  previous clause matched `Empty`.
- Selectors are defined but unused (so latent) in DL3009, DL3010, DL3022,
  DL3033, DL3041, DL3042 (`stage`), DL3045 (`stage`), DL3060, DL3066 and
  Shellcheck (`defaultOpts`, `stageIdx`, ...).

**Upheld by.** Guard and clause order.

**If broken.** Reordering the guards, or adding an earlier one, crashes with
`No match in record selector` on the first `RUN` of a file.

**Status.** **Encoded where the selectors were used.** DL3059's state is now `Maybe PreviousRun`, where `PreviousRun {flags, count}` has a single constructor, so its fields are total. The guards bind it with `Just previous <- state st`. Shellcheck's `opts s` was replaced by a total `currentOpts :: Acc -> ShellOpts` that matches `Empty` explicitly. **Not encoded** for the remaining accumulators, whose partial selectors exist but are never called (they are only pattern-matched, which `-Wincomplete-patterns` checks). Restructuring ten more rule types to remove unused selectors would be churn without a safety gain.

### I23. DL3023's state only ever holds a `FROM` instruction
**Invariant.** The state is `Maybe (Instruction args)`, but only `From`
instructions are stored. `aliasMustBe` returns `True` for anything else.

**Where.** `src/Hadolint/Rule/DL3023.hs:13-17`, `src/Hadolint/Rule.hs:237-241`.

**Upheld by.** The single `replaceWith (Just f)` for `f@(From _)`.

**If broken.** If any other instruction were stored, the check would silently
pass (`aliasMustBe` returns `True`).

**Status.** **Encoded.** DL3023's state is now `Maybe BaseImage`. It stores the `FROM`'s `BaseImage`, so nothing else can be stored.

### I24. Per-stage maps always contain the current stage index
**Invariant.** In the accumulators of DL3033, DL3041 and Shellcheck, `envs` /
`stageOpts` always contain the key `stageIdx`, so that `Map.adjust` /
`Map.update` on it change something.

**Where.** `src/Hadolint/Rule/DL3033.hs:124`, `src/Hadolint/Rule/DL3041.hs:156`,
`src/Hadolint/Rule/Shellcheck.hs:128,158,188`.

**Upheld by.** Every constructor site (`Empty` branches, `newStage`) inserts
the key it moves to.

**If broken.** `ENV`/`ARG`/`SHELL` updates are silently lost, giving wrong
version-pinning and ShellCheck results for later stages that inherit from this
one.

**Status.** **Not encoded.** Making "the current stage is in the map" structural would mean keeping the current stage's value outside the map (as Shellcheck already half does with `opts`) in three rules with intricate inheritance logic, with a real risk of changing results. The invariant holds at every constructor site today.

### I25. `simpleRule` predicates return `True` for "passes"
**Invariant.** The `Instruction args -> Bool` passed to `simpleRule` returns
`True` when the instruction is fine and `False` when it should be reported.

**Where.** `src/Hadolint/Rule.hs:186-200` and every `simpleRule` user
(about 50 rules).

**Upheld by.** The doc comment.

**If broken.** An inverted predicate flags every instruction except the
offending ones, and still type-checks.

**Status.** **Not encoded.** A `Pass | Fail` result type would touch about 50 rules for a convention that the shared `simpleRule` doc comment already states, and that every rule's tests exercise.

### I26. Stateful rules wrapped in `onbuild` only see `ONBUILD` instructions
**Invariant.** `onbuild rule` runs `rule` on the unwrapped contents of
`ONBUILD` instructions only. A stateful rule wrapped this way never sees
`FROM`, `SHELL`, `ARG` or `ENV`, so its stage tracking does not work. Code
that wraps a stateful rule has to accept this.

**Where.** `src/Hadolint/Rule.hs:272-280`; used with stateful rules in DL3009,
DL3033, DL3041, DL3042, DL3060, DL4001 and Shellcheck.

**Upheld by.** Nothing. See B11.

**If broken.** n/a: this describes the current (questionable) semantics.

**Status.** **Not encoded.** This is current semantics, and changing it would change results (B11).

---

## Shell analysis

### I27. `shellBasename` takes `last` of a non-empty list
**Invariant.** `last . Text.splitOn "/"` is safe because `splitOn` with a
non-empty separator never returns `[]`.

**Where.** `src/Hadolint/Shell.hs:121-122`.

**Upheld by.** A property of `Data.Text.splitOn`.

**If broken.** The program crashes on any `RUN` that goes through DL4006's
`SHELL` handling.

**Status.** **Encoded.** `shellBasename = Text.takeWhileEnd (/= '/')`. This is total, and equal to `last . splitOn "/"` on every input, including `""` and trailing slashes.

### I28. `getAllFlags` only calls `Text.tail` on text that starts with `-`
**Invariant.** `Text.tail arg` is guarded by the preceding
`"-" `isPrefixOf` arg`.

**Where.** `src/Hadolint/Shell.hs:266-273`.

**Upheld by.** Guard order.

**If broken.** A crash on an empty argument (`RUN foo ""`).

**Status.** **Encoded.** The guards now use `Text.stripPrefix "--"` / `Text.stripPrefix "-"` and bind the remainder, so the partial `Text.tail` is gone. The long-flag case computes `takeWhile (/= '=')` on the remainder, which equals the old `drop 2 . takeWhile (/= '=')`.

### I29. `Command.flags` are derived from `Command.arguments` and share their ids
**Invariant.** Each flag `CmdPart` has the `partId` of the argument it was
split from. Ids increase from left to right within a command, as ShellCheck
token ids do. `getArgsNoFlags`, `getFlagArg`, `dropFlagArg` and `getValueId`
rely on both facts. `getValueId` returns `maxBound` as a "no next argument"
sentinel.

**Where.** `src/Hadolint/Shell.hs:44-49,152-158,263-311`.

**Upheld by.** `parseShell` is the only producer in `src/`. `Command` is
exported with its constructor, and tests build it by hand.

**If broken.** Flags would be treated as packages, or a flag's value would be
taken from the wrong argument, causing false positives or negatives in the
version-pinning rules.

**Status.** **Not encoded.** `Command` and `CmdPart` are exported with their constructors, are pattern-matched by many rules (`Shell.Command name _ _`), and are built directly in tests. A smart constructor would need an abstract type with pattern synonyms throughout. The id-ordering assumption is a property of ShellCheck that types can't express.

### I30. `ParsedShell`'s fields are derived from `original`
**Invariant.** `parsed` is ShellCheck's parse of `original`, and
`presentCommands` is extracted from `parsed`.

**Where.** `src/Hadolint/Shell.hs:51-55,139-158`.

**Upheld by.** `parseShell` is the only producer. The constructor is exported,
and DL4006 and `shellcheck` pattern-match on it.

**If broken.** Rules that read `original` (DL3042, DL4006, Shellcheck) and
rules that read `presentCommands` would disagree.

**Status.** **Not encoded.** For the same reasons as I29: the constructor is public and pattern-matched (DL4006, `shellcheck`).

### I31. DL3042: `fromJust` only after `isJust`
**Invariant.** `fromJust val` is guarded by `isJust val` on the same line, and
by the `isNothing` guard before it.

**Where.** `src/Hadolint/Rule/DL3042.hs:115-121`.

**Upheld by.** Guard order and `&&` short-circuiting.

**If broken.** A crash on `ENV` without `PIP_NO_CACHE_DIR`.

**Status.** **Encoded.** `pipNoCacheDirSet` now uses a `case` on `lookup "PIP_NO_CACHE_DIR" pairs`. `fromJust`, `isJust` and `isNothing` are gone (`src/Hadolint/Rule/DL3042.hs`).

### I32. DL3000's `isWindowsAbsolute` needs at least two characters
**Invariant.** `Text.index path 0` and `Text.index path 1` require
`length path >= 2`.

**Where.** `src/Hadolint/Rule/DL3000.hs:22-25`.

**Upheld by.** **Nothing.** See bug B1.

**If broken.** hadolint crashes.

**Status.** **Not encoded, on purpose.** The only way to encode it (a total `isWindowsAbsolute`, as DL3045 has) fixes bug B1, which would change behaviour: hadolint would stop crashing. `DL3000.hs` was left untouched, also so that the crash message's call-stack line numbers stay identical.

### I33. DL3021's `endsWithSlash` needs a non-empty path after removing quotes
**Invariant.** `Text.last` requires a non-empty argument.

**Where.** `src/Hadolint/Rule/DL3021.hs:20-22`.

**Upheld by.** **Not upheld.** The `Text.null` guard tests the text *before*
`dropQuotes`. See bug B2.

**If broken.** hadolint crashes.

**Status.** **Not encoded, on purpose.** Same reason as I32: encoding it fixes bug B2. `DL3021.hs` was left untouched.

---

## Duplicated logic

### I34. Duplicated stage-tracking code must keep behaving the same
**Invariant.** Several rules carry hand copies of the same "track per-stage
facts and inherit them through `FROM <alias>`" machinery, and each pair is
meant to behave the same:
- DL3033 and DL3041: identical `Acc`, `registerEnvs`, `registerArg`,
  `newStage`, `envDefined`, `varInText`.
- DL3042 and DL3045: identical `Stage`/`Acc`/`rememberStage`.
- DL3009 and DL3060: identical `rememberStage`/`markFailures` structure.
- DL3000 and DL3045: two `isWindowsAbsolute`s. DL3045's is total, DL3000's is
  partial (I32).

**Where.** The files above.

**Upheld by.** Copy and paste.

**If broken.** Rules disagree about which `ENV`/`ARG`/`WORKDIR` is in scope.

**Status.** **Not encoded.** Sharing the code would mean a new internal module and coupling rules that the project keeps self-contained on purpose. The copies already differ slightly on purpose (DL3041 accepts `*` in versions). Sharing would also fix the DL3000 crash through the shared `isWindowsAbsolute` (I32).

### I35. TTY colour flag: `True` means "no colour"
**Invariant.** `Formatter.TTY.hWrite`'s `Bool` argument is passed straight to
`formatCheck`'s `nocolor`, even though `hWrite` names it `color`.

**Where.** `src/Hadolint/Formatter/TTY.hs:22-47`, `src/Hadolint/Formatter.hs:42`.

**Upheld by.** The argument is passed through unchanged.

**If broken.** Inverting the flag anywhere in the chain inverts `--no-color`.

**Status.** **Not encoded in the type.** A `ColorMode` type would change the public `formatCheck` used by the tests, for a single pass-through boolean. Instead, `TTY.hWrite`'s parameter was renamed to `nocolor` and documented, so the name now matches its meaning.

---

## Summary of step 2

| Encoded | Not encoded |
|---|---|
| I5, I6, I7, I8, I9, I12, I13, I14, I18, I19, I20, I21, I22 (where used), I23, I27, I28, I31 | I1, I2, I3, I4, I10, I11, I15, I16, I17, I22 (unused selectors), I24, I25, I26, I29, I30, I32, I33, I34, I35 |

Files changed: `src/Hadolint/Rule.hs`, `src/Hadolint/Process.hs`,
`src/Hadolint/Lint.hs`, `src/Hadolint/Shell.hs`,
`src/Hadolint/Config/{Configuration,Commandline,Environment}.hs`,
`src/Hadolint/Formatter/{Format,TTY,Json,Codacy,Codeclimate,JUnit,Sarif,SonarQube}.hs`,
the rule modules DL3002, DL3006, DL3009, DL3010, DL3012, DL3022, DL3023,
DL3024, DL3026, DL3033, DL3041, DL3042, DL3044, DL3045, DL3049, DL3057,
DL3059, DL3060, DL3061, DL3066, DL4001, DL4003, DL4004, DL4006 and
Shellcheck (most of them only for the new `customRule` signature),
`app/Main.hs` and `app/embedded.hs`. No test code and no `hadolint.cabal`
dependencies changed.

### How "no change in behaviour" was checked
- All 809 unit tests pass, unchanged.
- The original binary and the new one were each run on about 13,600
  invocations, recording stdout, stderr and exit code, and the results were
  diffed. **There were no differences.** The corpus: 1,877 Dockerfiles (every
  Dockerfile snippet in the test suite, each alone, concatenated per spec, and
  concatenated inside two stages, plus the reproductions of the bugs below).
  For each one: TTY and JSON on its own. In batches of 60: all ten output
  formats, `--file-path-in-report`, a full config file, every CLI override
  option, `--disable-ignore-pragma`, every `HADOLINT_*` environment variable,
  every `--failure-threshold` value, `--no-fail` and multiple `-o` outputs.
  Plus: `--help`, `--version`, no files, invalid format/threshold/label
  values, `--verbose` (configuration dump), broken and missing config files, a
  missing Dockerfile, stdin, precedence between environment, config and CLI,
  and bash completion for the options. JUnit timestamps were masked. The
  crashes B1 and B2 still produce byte-identical messages.
- The set of compiler warnings equals that of the original build (only the
  pre-existing `-Wname-shadowing` warnings in DL3066).

---

## Suspected bugs

These were found while reading. They are **not** fixed, because the task
requires identical behaviour. Each was reproduced with the original binary.

### B1. `WORKDIR` with a one-character or empty relative path crashes hadolint
```Dockerfile
FROM debian:12
WORKDIR a
```
Output: `hadolint: Data.Text...index: Index too large` (exit 1).
`WORKDIR ""` crashes the same way. Cause: I32 (`DL3000.isWindowsAbsolute`).

### B2. `COPY` with several sources and a quoted empty destination crashes hadolint
```Dockerfile
FROM debian:12
COPY a b ""
```
Output: `hadolint: Data.Text.last: empty input` (exit 1). Cause: I33.

### B3. Only one ShellCheck finding is reported per `RUN` line
```Dockerfile
FROM debian:12
RUN cd foo; echo $x; echo `ls`
```
Reports only `SC2006`. `SC2164` and `SC2086` are lost. Cause: the
ShellCheck rule collects findings with `Set.fromList`, and `Ord CheckFailure`
only compares `line` (I3), so all findings from one `RUN` collapse into one.

### B4. DL3010 forgets archives extracted in earlier stages
```Dockerfile
FROM debian:12 AS a
COPY x.tar /x.tar
RUN tar -xf x.tar
FROM debian:12
RUN true
```
No DL3010. Without the last two lines, DL3010 is reported on line 2. The step
resets the whole accumulator on every `FROM`, and failures are only computed
at the end.

### B5. Severity overrides can't be lowered from a higher-precedence source
`override: {error: [DL3059]}` in the config file plus `--style DL3059` on the
command line reports DL3059 as `error`. The lists are concatenated, and
`fixSeverity` always gives `error` > `warning` > `info` > `style`, whatever
the source.

### B6. `--ignore` help text says it replaces the config file's list, but it merges
`--help`: "A rule to ignore. If present, the ignore list in the config file is
ignored". In fact `ignored: [DL3059]` in the config plus `--ignore DL3000`
ignores both.

### B7. For the same label, the environment's label schema beats the command line
`HADOLINT_REQUIRE_LABELS=foo:url hadolint --require-label foo:text -V ...`
prints `foo: url`. `Map`'s `<>` is left-biased, and the environment comes first
in `env <> file <> cli`. This is the opposite of the precedence of every
scalar option (I10).

### B8. Config file errors are printed with `show`
A malformed config file prints the error as an escaped Haskell string literal,
with surrounding quotes and literal `\n`. Linting then continues with an empty
configuration and exits 0 (`app/Main.hs:92`). The verbose "Configuration file
used" line is also printed with `hPrint`, so it is quoted too
(`Configfile.hs:28`).

### B9. Only `--verbose` triggers the "configuration file used" message
`HADOLINT_VERBOSE=1` or `verbose: true` turns on the configuration dump but not
the config-file message. `Main` passes only the command line's
`partialVerbose` to `getConfigFromFile`.

### B10. Shell completion for `--format` is missing `gnu`
`Commandline.hs:155-165`: the `completeWith` list omits `gnu`, which the help
text and parser accept.

### B11. Stateful rules applied to `ONBUILD` ignore stage boundaries and `SHELL`
```Dockerfile
FROM debian:12 AS a
ONBUILD RUN curl -o /x http://x
FROM debian:12
ONBUILD RUN wget -q http://y
```
reports DL4001 on line 4 even though the two are in different stages. And
```Dockerfile
FROM mcr.microsoft.com/powershell:7
SHELL ["pwsh", "-Command"]
ONBUILD RUN Write-Host $foo
```
runs ShellCheck (SC2086) on PowerShell code. Cause: I26.

### B12. DL3009 tracks `dockerClean` but never reads it
`DL3009.hs`: `rememberDockerClean` updates `dockerClean`, but `markFailures`
ignores it, so removing `/etc/apt/apt.conf.d/docker-clean` has no effect on
the result. This may be intentional, but the state is dead.

### B13. `Monoid` instances for `DLSeverity` and `OutputFormat` break the identity law
See I8. Not observable through the CLI today.

### B14. `--file-path-in-report` is not applied to parse errors in the codeclimate formats
```
printf 'FROM debian:12\nFOO bar\n' > perr
hadolint -f codeclimate --file-path-in-report REPORTED perr
```
The issue's `location.path` is `perr`. With `-f sonarqube` it is `REPORTED`.
`Codeclimate.errorToIssue` uses the parser's `sourceName`.
