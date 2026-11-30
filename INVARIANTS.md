# Invariants in hadolint

Found by reading `src/` and `app/`. Each entry: the invariant, where it lives,
how it is upheld today, and what breaks if it is violated.
Line numbers in the "Where" lines refer to the sources as they were when the
analysis was done (before any change). Each entry ends with a **Status**
saying whether and how it was encoded in the type system.

## Summary of changes (step 2)

All behaviour is unchanged: the 809 existing tests pass without edits, and a
differential run of the original and the new binary (56 command lines over
every output format, config file, environment variable and flag family I
could think of, including parse errors, the crash from S1, stdin and a missing
file) gives byte-identical output and exit codes (except the program name
inside usage/error text, and the timestamp in the JUnit report).

## Invariants

### I1 — Severity names are defined in several places that must agree
- **Invariant:** The set of `DLSeverity` constructors and their textual names
  (`error`, `warning`, `info`, `style`, `ignore`, plus the alias `none`) are
  spelled out independently in each place below; they must agree.
- **Where:** `src/Hadolint/Rule.hs:43-56` (`readEitherSeverity`,
  `readMaybeSeverity`), `Rule.hs:64-69` (`Pretty`),
  `Formatter/Format.hs:102-110` (`severityText`, wildcard `_ -> ""`),
  `Formatter/Codeclimate.hs:104-111`, `Formatter/TTY.hs:49-56`,
  `Formatter/Sarif.hs:158-163` (wildcards), `Rule/Shellcheck.hs:210-216`
  (`getDLSeverity`, wildcard `_ -> DLErrorC`), `Config/Commandline.hs:262-276`
  (help text and `completeWith` list).
- **Upheld by:** copy-paste. Two parsers (`Either` and `Maybe` flavour) are two
  independent tables; formatters use `_ ->` fall-through clauses, so a new
  constructor compiles silently and lands in the wrong bucket.
- **If broken:** a new severity is accepted by one reader and not the other, is
  printed as `""` or `note`/`error` in some formatter, or is missing from shell
  completion.
- **Status:** **Encoded.** `Rule.hs` now has one exhaustive table, `severityName`; `Pretty DLSeverity`, `readMaybeSeverity` and `readEitherSeverity` are all derived from it (the parser enumerates `[minBound ..]` via new derived `Enum, Bounded`; `none` stays as an explicit alias). The `_ ->` fall-throughs in `Format.severityText`, `Codeclimate.severityText`, `TTY.colorizedSeverity`, `Sarif.toSeverity` and `Shellcheck.getDLSeverity` were replaced by explicit constructors, so adding a severity (here or in ShellCheck) is now a non-exhaustive-pattern warning at each site. *Not encoded:* the `--failure-threshold` help text and `completeWith` list in `Commandline.hs` (free text / a shell-completion list, left as is to keep completion output byte-identical).

### I2 — The order of the `DLSeverity` constructors *is* the threshold semantics
- **Invariant:** `DLErrorC < DLWarningC < DLInfoC < DLStyleC < DLIgnoreC`.
  "failure threshold" and the exit code use `<=` on this order.
- **Where:** `Rule.hs:16-23` (`deriving Ord`), `app/Main.hs:27-30`
  (`severity f <= cutoff`), `Lint.hs:71-73` (`severity /= DLIgnoreC`).
- **Upheld by:** the declaration order of the data type plus `deriving Ord`.
  Nothing says that reordering the constructors changes the exit code.
- **If broken:** `--failure-threshold` silently inverts/shifts; exit codes of
  every run change.
- **Status:** **Encoded.** The derived `Ord DLSeverity` was replaced by an explicit `severityRank` (exhaustive, with a comment explaining that threshold semantics depend on it). Reordering constructors no longer changes behaviour, and adding one forces a decision about its rank. The comparison sites (`Main.noFailure`, `Lint.ignoreFilter`) are unchanged.

### I3 — "Last one wins" `Semigroup DLSeverity` is relied on by config merging; Monoid laws do not hold
- **Invariant:** `a <> b = b` for `DLSeverity` (and `OutputFormat`). The
  merge of two `PartialConfiguration`s uses `a14 <> b14` on
  `Maybe DLSeverity` and so silently depends on it. The `Monoid` instances
  (`mempty = DLIgnoreC`, `mempty = TTY`) violate the right-identity law
  (`x <> mempty /= x`).
- **Where:** `Rule.hs:59-61`, `Formatter/Format.hs:55-59`,
  `Config/Configuration.hs:150` (`(a14 <> b14)`), contrast the explicit
  `b12 <|> a12` two lines above.
- **Upheld by:** the instance definitions happening to be "right biased".
- **If broken:** changing the instance (e.g. to `max`) changes which
  failure-threshold wins between env / file / command line, with no hint at the
  call site. Using `mconcat`/`foldMap` on these types gives wrong answers.
- **Status:** **Partly encoded.** The hidden dependency is removed: `PartialConfiguration`'s `<>` now uses `partialFailureThreshold b <|> partialFailureThreshold a`, the same as the other scalar fields, so it no longer depends on the instance. *Not encoded:* the `Semigroup`/`Monoid` instances themselves for `DLSeverity` and `OutputFormat` were left (they are public API and removing them could break users); they now carry a doc comment saying they are right-biased, not lawful monoids.

### I4 — Output-format names are defined in several places that must agree
- **Invariant:** every `OutputFormat` constructor has exactly one name, readable
  and printable, consistent across all sites.
- **Where:** `Formatter/Format.hs:28-39` (type), `:41-52` (`Pretty`),
  `:78-89` (`readMaybeOutputFormat`), `Formatter.hs:23-37` (dispatch, must
  cover every constructor), `Config/Commandline.hs:143-166` (help text and
  `completeWith` list), `app/Main.hs:36-39` (formats that force exit 0).
- **Upheld by:** copy-paste; the dispatch is exhaustive (compiler-checked), the
  rest are not.
- **If broken:** a format that can be printed but not parsed (or vice versa),
  missing shell completion, wrong exit code.
- **Status:** **Encoded.** Same treatment as I1: `outputFormatName` is the single exhaustive table in `Formatter/Format.hs`; `Pretty OutputFormat` and `readMaybeOutputFormat` derive from it (new derived `Enum, Bounded`). *Not encoded:* the help text / `completeWith` list in `Commandline.hs` (it already disagrees, see S6; fixing it would change completion output) and the `exitProgram` special-casing in `Main.hs` (see S7: it is a policy, not a name table).

### I5 — `LabelType` names are defined in two places that must agree
- **Where:** `Rule.hs:112-153` (`readEitherLabelType` vs `Pretty LabelType`).
- **Upheld by:** copy-paste. (`""` is an extra accepted spelling of `text`.)
- **If broken:** a label type that can be configured but is printed
  differently/unknown in `--verbose` output, or the reverse.
- **Status:** **Encoded.** `labelTypeName` is the single exhaustive table; `Pretty LabelType` and `readEitherLabelType` derive from it (`Enum, Bounded` added; `""` remains an explicit alias of `text`).

### I6 — `Ord CheckFailure` compares only the line and is inconsistent with `Eq`
- **Invariant:** callers must know that two failures on the same line but with
  different code/message compare `EQ` yet are `/=`.
- **Where:** `Rule.hs:94-95`. Consumers: `Formatter/Format.hs:96`
  (`Seq.unstableSort`, intended), `app/embedded.hs:57` (same),
  `Rule/Shellcheck.hs:47-51` (`Set.fromList` of failures — all on one line, so
  they collapse; see *Suspected bugs* S2), `Rule/DL3010.hs:35`,
  `DL3057.hs:44`, `DL3049.hs:49` (`Set.map makeFail`, collapses by line —
  intentional there).
- **Upheld by:** nothing; it is a convention that `Ord` is "sort key only".
- **If broken:** failures silently disappear when put in a `Set`/`Map`, or sort
  order among same-line failures changes.
- **Status:** **Not encoded.** `Ord CheckFailure` is used on purpose as "sort by line" by `Seq.unstableSort`; replacing it (e.g. by `sortOn line`, or a total order) would change the order of same-line failures and de-duplication behaviour (S2), i.e. the output. Documented here and in S2 instead.

### I7 — Output order of same-line failures depends on the order of rules in `Process.failures`
- **Invariant:** reports are sorted by line only (unstable sort), so the order
  of failures on the same line is determined by the order rules are `<>`-ed in
  `failures` and by the (unspecified) behaviour of `Seq.unstableSort`.
- **Where:** `Process.hs:131-208`, `Formatter/Format.hs:96`, `app/embedded.hs:57`.
- **Upheld by:** nobody reorders the list.
- **If broken:** output order for every Dockerfile with several findings on a
  line changes (diff noise, broken golden files).
- **Status:** **Not encoded.** It is an emergent property of rule order plus an unstable sort; making it explicit would require changing the sort or the reporting order. Any change here changes output, so it is only documented.

### I8 — Processing pipeline order, and `DLIgnoreC` never reaches a formatter
- **Invariant:** failures must go `Process.run` (inline pragmas) →
  `Lint.fixSeverity` (override severities, then drop `--ignore`d codes and
  `DLIgnoreC`) → `toResult` (sort) → formatter. Formatters assume no failure
  with severity `DLIgnoreC` (`severityText` maps it to `""`). Severity
  overrides are applied in the order style, info, warning, error, so *error
  wins* if a code is listed in several override lists.
- **Where:** `Lint.hs:60-87`, `Formatter/Format.hs:102-110`,
  `app/embedded.hs:46-59` (re-implements the pipeline by hand), rules that are
  off by default via `severity = DLIgnoreC` (`DL1001`, `DL3057`).
- **Upheld by:** function composition order in `Lint.analyze`/`fixSeverity`;
  `Process.run` is also public and *does not* do the filtering.
- **If broken:** empty severity strings in reports; off-by-default rules
  suddenly reported; the wasm build and CLI diverge.
- **Status:** **Not encoded.** `DLIgnoreC` could be separated from reportable severities with a second type, but that touches every rule (`severity = DLWarningC` etc.), every formatter and the tests (which build `CheckFailure` directly), for little safety. The only compile-time help added is that the formatters' severity mappings are now exhaustive (see I1), so a `DLIgnoreC` mapping is at least explicit. The pipeline duplication in `embedded.hs` is I26.

### I9 — "No `FROM` seen yet" is a separate state (`Empty`) in ~20 stateful rules
- **Invariant:** each stateful rule's accumulator has an `Empty` (or `Nothing`)
  constructor meaning "no `FROM` yet", and every transition function must
  handle it, each with *its own* policy (DL3009 fabricates a `scratch` stage,
  DL3002 ignores the instruction, DL3010 creates state, ...). Fields such as
  "current stage" are only valid in the `Acc` constructor.
- **Where:** `Rule/DL3002.hs:12-15`, `DL3006.hs:15`, `DL3009.hs:10-17`,
  `DL3010.hs:14-19`, `DL3022.hs:9-12`, `DL3045.hs:23-25`, `DL3049.hs:23-26`
  (and the other label rules `DL3051-3058`), `DL3057.hs:17-20`,
  `DL3059.hs:8-11`, `DL3060.hs`, `Shellcheck.hs:16-24`.
- **Upheld by:** each `rememberX`/`markX` function pattern matching both
  constructors by hand. Dockerfiles that start with `ARG`, `ONBUILD`, or have
  no `FROM` exercise `Empty`.
- **If broken:** missing clause = incomplete pattern crash (only a warning at
  build time since `-Wincomplete-patterns` is not an error), or a rule
  silently reports nothing.
- **Status:** **Not encoded.** Every rule has a *different* policy for "before the first FROM" (fabricate a scratch stage, drop the instruction, create fresh state...), and tests pin those policies down; a shared "stage-aware accumulator" abstraction would either change behaviour or be an abstraction with a case per rule. One part was deduplicated (see I25), and the Shellcheck accumulator was simplified (see I28).

### I10 — A rule's code lives in four places that must agree
- **Invariant:** module name `Hadolint.Rule.DLnnnn`, the literal
  `code = "DLnnnn"` inside it, its entry in `Process.failures`, and its entry
  in `hadolint.cabal` `exposed-modules` (plus the test `other-modules`) must
  all refer to the same rule; every rule must be listed in `Process.failures`
  or it never runs.
- **Where:** `Process.hs:12-85` (imports) and `:131-208` (list),
  `hadolint.cabal:36-140`, each `Rule/DL*.hs` (`code = ...`),
  `RuleCode`'s `IsString` instance (`Rule.hs:72-82`) accepts any literal.
- **Upheld by:** convention and review.
- **If broken:** a rule that never runs; two rules reporting the same code; a
  typo'd code that cannot be ignored or overridden by users.
- **Status:** **Not encoded.** Enforcing it needs either Template Haskell / generated code (not allowed: no new dependencies beyond what is in the cabal file, and it would hurt readability) or touching ~70 rule modules to carry their code in a value that `Process` consumes. Left as a convention; the existing test-suite has a spec per rule.

### I11 — `onbuild` pairs an `isOnbuild` predicate with a partial-looking unwrap
- **Invariant:** `unwrapOnbuild` is only meaningful for `OnBuild` instructions;
  its fallback clause is dead and only correct because `prefilter isOnbuild`
  runs first. Separately, every rule that inspects `RUN`/`COPY`-like
  instructions must be written `rule = r <> onbuild r` to cover `ONBUILD`
  (not enforced; rules like DL3003 do not).
- **Where:** `Rule.hs:271-279`; `Rule/DL3001.hs:9`, `DL3004.hs:8`, `DL3047.hs:10`,
  `DL3062.hs:9`, `DL3064.hs:9`, ... (the `<> onbuild` convention).
- **Upheld by:** the two helper definitions staying adjacent; review for the
  convention.
- **If broken:** a change to `isOnbuild` without the unwrap leaves
  `OnBuild` instructions un-unwrapped and rules mis-apply; forgetting
  `onbuild` silently disables a rule inside `ONBUILD`.
- **Status:** **Partly encoded.** `onbuild` is now a single `Foldl.Fold` rewrap with one `OnBuild` match, so the predicate and the unwrap cannot drift and there is no dead fallback clause. *Not encoded:* the convention that rules must be written `r <> onbuild r`: some rules intentionally do not apply inside `ONBUILD`, so it cannot be mandated by type.

### I12 — Pragma rule lists are never empty
- **Invariant:** a parsed `ignore=` list has at least one entry.
- **Where:** `Pragma.hs:20-51` (guards `Just ignores@(_ : _)`),
  `Pragma.hs:82` (`sepBy1`), `Pragma.hs:58-65` (`Maybe [Text]`).
- **Upheld by:** `sepBy1` in the parser, plus a redundant runtime `_ : _`
  pattern in three folds.
- **If broken:** an empty list would insert an empty ignore set (harmless) or
  the guard hides a parser bug.
- **Status:** **Encoded.** The pragma parsers (`ruleList`, `ignore`, `ignoreParser`, ...) now return `NonEmpty Text` (built as `(:|) <$> p <*> many (sep >> p)`, which is what `sepBy1` is), and the three folds in `Pragma.hs` no longer need the `_ : _` guard. The exported `parseIgnorePragma :: Text -> Maybe [Text]` keeps its type for DL1001 and the tests.

### I13 — `stageIgnored` always has an entry below any line; ordering of the fold matters
- **Invariant:** `Process.stageIgnores` builds `0 : [keys < line]` and takes
  `last`, which is total only because the list always starts with `0`.
  `Pragma.stageIgnored` relies on instructions being folded in file order: a
  stage pragma comment (key `line+1`) must be seen *before* the `FROM` on that
  line, otherwise the `FROM` clause overwrites it with an empty set.
- **Where:** `Process.hs:116-120`, `Pragma.hs:32-42`.
- **Upheld by:** the `0:` seed; the parser delivering instructions in order.
- **If broken:** `last []` crash; stage-level ignores silently lost.
- **Status:** **Partly encoded.** `Process.stageIgnores` no longer uses `last` on a list that is non-empty only because of the `0:` seed; it uses `IntMap.lookupLT`, which is total (same result for every line number >= 1; with the old code a line number <= 0 could also hit key 0, which cannot be produced by the parser). *Not encoded:* the dependence of `Pragma.stageIgnored` on folding in file order (`Foldl` gives no way to say it).

### I14 — `shellBasename` uses `last` of `splitOn`, which is non-empty
- **Where:** `Shell.hs:122`.
- **Upheld by:** `Text.splitOn` never returning `[]` (a library property, not
  visible in the type).
- **If broken:** `last []` crash in DL4006 for some command name.
- **Status:** **Encoded.** `shellBasename = Text.takeWhileEnd (/= '/')`, which is the same function (the text after the last `/`) without a partial `last`.

### I15 — `getAllFlags` calls `Text.tail` after `"-" isPrefixOf` and `/= "-"` guards
- **Where:** `Shell.hs:268-274`.
- **Upheld by:** the *order* of the guards: `arg == "-"` must precede the
  `"-"` prefix test, otherwise `Text.tail ""` crashes.
- **If broken:** crash on a lone `-` argument if the clauses are reordered.
- **Status:** **Encoded.** The `"-"` clause now binds the rest with `Text.stripPrefix "-" arg`, so there is no `Text.tail` that depends on guard order.

### I16 — `ParsedShell`'s three fields are one fact stored three times
- **Invariant:** `presentCommands` must be the commands extracted from `parsed`,
  which must be the parse of `original`. Also `Command.flags` are derived from
  `Command.arguments` and share their `partId`s; flag/value association
  assumes `partId`s increase in source order (`getValueId`).
- **Where:** `Shell.hs:35-50` (types, constructors and selectors exported by a
  module with no export list), `:138-155` (`parseShell`, the only constructor
  call), `:276-295`, `:300-310`, `Rule/DL4006.hs:37`.
- **Upheld by:** `parseShell` being the only place that builds one (by
  convention; the constructor is public).
- **If broken:** `original` and `presentCommands` disagree: shellcheck runs on
  other text than the rules inspect.
- **Status:** **Partly encoded.** `Hadolint.Shell` now has an export list and does not export the `ParsedShell` constructor (only the selectors `original`, `parsed`, `presentCommands`); `parseShell` is the only way to build one, so the three fields cannot disagree. The two places that pattern-matched on the constructor (`Shell.findPipes`, `shellcheck`, `DL4006`) use the selectors. *Not encoded:* `Command`/`CmdPart` stay public because tests construct them directly (and they must, to test `getFlagArg` and friends), and the "ids ascend in source order" assumption comes from ShellCheck's `Id` allocation.

### I17 — `getValueId` uses `maxBound` as a "no value" sentinel
- **Where:** `Shell.hs:297-298`, used by `dropFlagArg` (`:285-288`) and
  `getFlagArg` (`:293-294`).
- **Upheld by:** no argument ever having id `maxBound`.
- **If broken:** a flag without a value would match an argument whose id is
  `maxBound` and drop/return it.
- **Status:** **Encoded.** `getValueId` now returns `Maybe Int`; `dropFlagArg` and `getFlagArg` only collect ids that exist, so there is no `maxBound` sentinel.

### I18 — `DL3042` calls `fromJust` guarded by `isJust`
- **Where:** `Rule/DL3042.hs:117-121`.
- **Upheld by:** the guard on the previous line of the same clause.
- **If broken:** crash if the guards are reordered.
- **Status:** **Encoded.** `DL3042.pipNoCacheDirSet` is one `case` on `lookup`; `fromJust`, `isJust`, `isNothing` are gone.

### I19 — `DL3021.endsWithSlash` calls `Text.last` on a possibly-empty text
- **Invariant:** `dropQuotes t` must be non-empty. The code only checks
  `Text.null t` *before* `dropQuotes`.
- **Where:** `Rule/DL3021.hs:21-22`.
- **Upheld by:** **not upheld** — see S1.
- **If broken:** the process crashes.
- **Status:** **Not encoded.** Making `endsWithSlash` total would stop the crash described in S1, which changes behaviour; the task says to report, not fix. Left untouched.

### I20 — `Main` requires a non-empty file list, established by clause order
- **Invariant:** `NonEmpty.fromList $ dockerfiles cmd` is only safe because
  `execute`'s second clause rejects `dockerfiles = []` first.
- **Where:** `app/Main.hs:51-56`, `:46`.
- **Upheld by:** pattern-clause order of `execute`.
- **If broken:** `NonEmpty.fromList []` crash for `hadolint` with no files.
- **Status:** **Encoded.** `execute` now does `NonEmpty.nonEmpty (dockerfiles cmd)` and passes the `NonEmpty FilePath` to `runLint`, so `runLint` cannot be reached with an empty list and `NonEmpty.fromList` is gone from `Main`. Same messages and exit codes (verified).

### I21 — `lintIO` assumes `lint` returns as many results as inputs
- **Invariant:** `NonEmpty.fromList (lint config parsedFiles)` requires
  `length (lint c xs) == length xs` and `xs` non-empty.
- **Where:** `Lint.hs:28-40`, `:44-56`.
- **Upheld by:** `lint` being a list comprehension/`fmap`, and the input being a
  `NonEmpty` at the call site (the compiler cannot see either).
- **If broken:** crash.
- **Status:** **Encoded.** `Lint.lint` is now polymorphic in `Traversable t` (using `parTraversable rseq`, which `parList rseq` is the list instance of) and returns the same shape it was given; `lintIO` maps over the `NonEmpty` and no longer calls `NonEmpty.fromList`. Existing list callers (tests) still typecheck.

### I22 — `Configuration` and `PartialConfiguration` are 14-field positional records that must line up
- **Invariant:** field *n* of `Configuration` corresponds to field *n* of
  `PartialConfiguration`, and every positional consumer lists them in the same
  order. Neighbouring fields share types (`[RuleCode]` ×5, `Maybe Bool` ×5), so a
  transposition compiles.
- **Where:** `Config/Configuration.hs:41-53` (`def`), `:55-72`
  (`applyPartialConfiguration`), `:128-146` (`Semigroup`), `:148-162`
  (`Monoid`), `Config/Commandline.hs:76-93` and `Config/Environment.hs:20-35`
  (applicative chains), `Configuration.hs:80-100` (`Pretty`, omits `verbose`).
- **Upheld by:** care.
- **If broken:** e.g. `--warning` rules applied as `--error` rules; wrong merge
  rule applied to a field.
- **Status:** **Partly encoded.** `Default Configuration`, `applyPartialConfiguration`, `Semigroup` and `Monoid PartialConfiguration` now use record syntax with field names, so a transposition cannot compile, and the merge rule of each field sits next to it. *Not encoded:* the applicative chains in `Commandline.parseConfiguration` and `Environment.getConfigFromEnvironment` are inherently positional (`PartialConfiguration <$> ... <*> ...`); fixing that needs a generic/record-applicative library. `Pretty Configuration` omitting `verbose` is S8.

### I23 — Configuration source precedence is encoded in the direction of `<>`
- **Invariant:** `env <> file <> commandline`: later source wins for scalar
  fields (`b <|> a`), lists are concatenated (`a <> b`). The help text for
  `--ignore` says the config file's list is ignored when the flag is given, which
  the merge does not do (see S3).
- **Where:** `app/Main.hs:84-87`, `Config/Configuration.hs:128-146`,
  `Config/Commandline.hs:197-203`.
- **Upheld by:** operand order at the call site.
- **If broken:** command-line options are overridden by environment variables.
- **Status:** **Partly encoded.** The precedence rule is now documented on the `Semigroup PartialConfiguration` instance, and each field's direction (`b <|> a` vs `a <> b`) is spelled out by name (see I3, I22). The call order in `Main` and the help-text mismatch (S3) are not encoded.

### I24 — `zipWithDef` is only correct because the single-element clauses come first
- **Invariant:** `[] [f]` and `[p] []` must be matched before the general
  `[] (f:fs)` / `(p:ps) []` clauses, which would append an extra default pair.
- **Where:** `Formatter.hs:62-68`.
- **Upheld by:** clause order.
- **If broken:** one extra output to stdout/default format per run.
- **Status:** **Encoded.** `zipWithDef` was restructured: a single guard for "both empty", then a local `go` whose four clauses are disjoint, so clause order no longer matters. Checked against the old definition for every combination of 0-4 paths and 0-4 formats.

### I25 — The "pretend there is a `scratch` base image" placeholder is duplicated
- **Where:** `Rule/DL3009.hs:105-107` (`emptyImage`), `Rule/DL3060.hs:80-92`
  (`scratch`); both must be the same value.
- **Upheld by:** copy-paste.
- **If broken:** the two rules treat pre-`FROM` instructions differently.
- **Status:** **Encoded.** One `Hadolint.Utils.placeholderBaseImage`, used by DL3009 and DL3060; `emptyImage` and `scratch` are removed.

### I26 — The wasm entry point duplicates the lint pipeline
- **Invariant:** `doLint` in `app/embedded.hs` must do the same as
  `Lint.lint` + `Format.toResult` (analyze, sort, wrap in `Result`).
- **Where:** `app/embedded.hs:46-59` vs `Lint.hs:44-56`, `Format.hs:91-96`.
- **Upheld by:** copy-paste. It is only built for `wasm32`, so a native CI does
  not compile it.
- **If broken:** the web linter and the CLI report different things.
- **Status:** **Not encoded.** `app/embedded.hs` is only compiled for `wasm32`, which this environment cannot build, so a change there cannot be verified. The obvious fix is `Format.toResult "Dockerfile" (fmap (Hadolint.analyze def) res)`, which is exactly what `doLint` hand-writes; left as a recommendation.

### I27 — `Result` is "either parse error or checks", but both are fields; `Main.noFailure` relies on clause order
- **Invariant:** if `errors` is non-empty, `checks` is empty (`toResult`);
  `noFailure`'s third clause treats *any* non-empty `errors` as failure, and its
  second clause only fires after the first has excluded `checks = Empty`.
- **Where:** `Formatter/Format.hs:91-96`, `app/Main.hs:26-30`; tests and the
  wasm module build `Result` directly.
- **Upheld by:** `toResult` being the usual constructor; clause order.
- **If broken:** a parse error with checks, or exit code 0 on a parse error.
- **Status:** **Not encoded.** `Result` is a public record built by tests and the wasm module; changing it to a sum type (`Either error checks`) would touch every formatter and test. `Main.noFailure` still depends on clause order.

### I28 — Shellcheck rule: `opts` must equal `stageOpts ! stageIdx`
- **Invariant:** the `opts` field mirrors the entry of `stageOpts` at
  `stageIdx`; `defaultOpts` is the starting point of every new stage. Six
  functions (`newStage`, `addVars`, `setShell`, `shellPragma`, each with an
  `Empty` variant) must update both consistently.
- **Where:** `Rule/Shellcheck.hs:15-24`, `:59-170`.
- **Upheld by:** hand-copied updates.
- **If broken:** a later `FROM` inherits the wrong shell / env vars; lint
  results for `RUN` change.
- **Status:** **Encoded.** The `opts` field is gone from the accumulator; the current options are `currentOpts` = `stageOpts[stageIdx]`, and `addVars` / `setShell` / `shellPragma` all go through one `setCurrentOpts`, replacing the six hand-copied record rebuilds. (The "before first FROM" `Empty` state remains; see I9.)

### I29 — Stage names are only strings
- **Invariant:** a stage is looked up by image name or alias text; a name
  that refers to a previous stage cannot be distinguished from an external
  image with the same name (DL3045, DL3060, DL3009, DL4006, DL3057, DL3049...).
  `DL3009`/`DL3060` key the `stages` map by *base image name*, not by alias;
  the lookup `Map.lookup als stages` means "is this alias used as a base
  image".
- **Where:** `Rule/DL3009.hs:56-59`, `DL3060.hs:57-62`, `DL3045.hs`,
  `DL4006.hs:56-60`, `Shellcheck.hs:75-95`.
- **Upheld by:** convention.
- **If broken:** wrong inheritance of per-stage facts.
- **Status:** **Not encoded.** Docker itself resolves `FROM x` / `COPY --from=x` by string (a stage name shadows an image name), so a distinct `StageName` type would not remove the ambiguity, only rename it.

### I30 — Inconsistent "non-POSIX shell" detection
- **Invariant:** `Shell.nonPosixShells` is used with `isInfixOf` against the
  shell string in `shellcheck` and with `isPrefixOf` against the script in DL4006's
  `isNonPosixShell`; the two notions should agree.
- **Where:** `Shell.hs:80-84`, `:112`, `Rule/DL4006.hs:37-38`.
- **Upheld by:** nothing.
- **If broken:** DL4006 and shellcheck disagree on which `SHELL` is non-POSIX.
- **Status:** **Not encoded.** Aligning them changes which `SHELL`s DL4006 treats as non-POSIX, i.e. behaviour. Listed here for the maintainers.

## Suspected bugs

Not fixed (per the task). Reproductions use the binary built from the original
sources.

- **S1 — DL3021 crashes on an empty quoted `COPY` target.**
  `printf 'FROM debian:10\nCOPY a b ""\n' > Dockerfile; hadolint Dockerfile`
  → `hadolint: Data.Text.last: empty input … DL3021.hs:22`, exit 1.
  `Rule/DL3021.hs:21-22` checks `Text.null t` before `dropQuotes`, not after.
- **S2 — Only one shellcheck finding per `RUN` is reported.**
  `printf 'FROM debian:10\nRUN echo $a $b $c; ls $x\n' > Dockerfile`
  prints a single `SC2086` for line 2. `Rule/Shellcheck.hs:47-51` puts the
  failures into a `Set`; `Ord CheckFailure` compares lines only (I6), and all
  of them share the line, so they collapse to one (so even different SC codes
  on the same `RUN` would collapse).
- **S3 — `--ignore` help text does not match behaviour.** Help says "If present,
  the ignore list in the config file is ignored", but the lists are
  concatenated. With `ignored: [DL3006]` in a config file and
  `--ignore DL3003` on the command line, both rules are ignored
  (`Config/Commandline.hs:197-203`, `Config/Configuration.hs:67-72`).
- **S4 — Missing explicit config file is an uncaught exception.**
  `hadolint -c /nonexistent Dockerfile` →
  `hadolint: /nonexistent: withBinaryFile: does not exist` with a backtrace
  (`Config/Configfile.hs:33-39`); a parse error in the same file is reported
  gracefully.
- **S5 — Stage-level ignore pragma does not cover the `FROM` line that follows it.**
  `# hadolint stage ignore=DL3006` followed by `FROM debian` still reports
  DL3006 on line 2: pragma key is `line+1` and `stageIgnores` uses strict
  `x < line` (`Process.hs:116-120`, `Pragma.hs:32-35`). May be intended, but
  it differs from how the single-line pragma works.
- **S6 — Shell completion for `--format` omits `gnu`.**
  `Config/Commandline.hs:152-162` lists nine of the ten formats.
- **S7 — `gitlab_codeclimate` does not force exit 0 while `codeclimate` does.**
  `app/Main.hs:36-39` special-cases `CodeclimateJson` and `Codacy` only.
  Possibly deliberate; flagged because the two formats are siblings.
- **S8 — `Pretty Configuration` omits `verbose`.** `Config/Configuration.hs:80-100`
  prints every field except `verbose` in `--verbose` mode.
