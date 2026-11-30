# Invariants in hadolint

Each entry: the invariant, where it lives, how it is upheld today, what goes
wrong if it breaks, and (second half of the task) whether it is now encoded in
the types. Line numbers refer to the code **before** the step-2 changes.

## Invariants

### I1 – Every rule module is registered, and in the right place
Every `Hadolint.Rule.DLxxxx` module must appear (a) in the `<>` chain in
`Process.failures`, (b) as an import there, and (c) in `hadolint.cabal`.
Rules that also apply inside `ONBUILD` must additionally be wrapped by hand as
`rule = x <> onbuild x`.
- Where: `src/Hadolint/Process.hs:140-216` (chain), `:16-90` (imports), `hadolint.cabal`,
  `src/Hadolint/Rule.hs:272` (`onbuild`), e.g. `Rule/DL3001.hs:10`.
- Upheld: by convention / by hand. 72 DL modules and 72 registrations today.
- If broken: a rule silently never runs (no compile error for a missing registration),
  or silently ignores `ONBUILD RUN ...`.
- Status: **Not encoded.** The registration list is data spread over three files; encoding it would need Template Haskell or a generated module, which is heavier than the risk. (The 72/72 correspondence was verified by hand.)

### I2 – A rule's `code` string equals its module name
`Hadolint.Rule.DL3042` must emit `RuleCode "DL3042"` etc.; the same string is used by
`--ignore`, `# hadolint ignore=`, severity overrides and the docs.
- Where: the `code = "DLxxxx"` binding in every `src/Hadolint/Rule/DL*.hs`;
  `Rule.hs:73` (`RuleCode` is an unchecked `Text` newtype with `IsString`).
- Upheld: copy/paste discipline (checked by script: all 72 currently match).
- If broken: ignores/overrides for that code stop working; reports show the wrong code.
- Status: **Not encoded.** Would need every rule module to export its code and `Process` to cross-check, touching 72 files for a mistake that tests of each rule (which assert on the code) already catch.

### I3 – The severity enumeration order is meaningful
`DLSeverity`'s derived `Ord` (Error < Warning < Info < Style < Ignore) is used as
"strictness": `severity f <= failureThreshold` decides the exit code.
- Where: `Rule.hs:20-26`, `app/Main.hs:27-29`.
- Upheld: by the order of constructors in the `data` declaration; no comment.
- If broken: reordering constructors changes exit codes for every user.
- Status: **Partly encoded:** documented on `DLSeverity` in `Rule.hs` (comment stating that constructor order is load-bearing). The type system cannot express "this Ord is semantic" without replacing derived `Ord` by an explicit rank, which would only move the same assumption.

### I4 – `DLIgnoreC` never reaches a formatter
`DLIgnoreC` means "rule is off". `Lint.fixSeverity` drops those failures, so formatters
only ever see Error/Warning/Info/Style. Formatters handle `DLIgnoreC` with `_ ->`
wildcards (`""`, `"note"`, plain text, `DLErrorC`) that are unreachable today.
- Where: `Lint.hs:84-87` (filter), `Formatter/Format.hs:103-110`,
  `Formatter/Codeclimate.hs:105-111`, `Formatter/TTY.hs:50-56`, `Formatter/Sarif.hs:159-163`,
  `Rule/Shellcheck.hs:208-216` (ShellCheck→DL mapping).
- Upheld: ordering of pipeline stages; wildcard clauses hide any new constructor.
- If broken: a new severity would be silently rendered as `""`/`note`/error.
- Status: **Encoded.** The `_ ->` wildcards on `DLSeverity`/ShellCheck `Severity` in `Format.severityText`, `Codeclimate.severityText`, `TTY.colorizedSeverity`, `Sarif.toSeverity` and `Shellcheck.getDLSeverity` are replaced by explicit constructors, so adding a severity is now a `-Wincomplete-patterns` warning in each. A separate "reportable severity" type was **not** introduced: it would change `CheckFailure`, which is public API and constructed by every rule and test.

### I5 – Parsers and printers of the same enum stay in sync
`DLSeverity`: `readEitherSeverity`, `readMaybeSeverity`, `Pretty`. `OutputFormat`:
`readMaybeOutputFormat`, `Pretty`. Also `LabelType`. Each is a hand-written table.
`--format` / `--failure-threshold` help and `completeWith` lists are a further copy.
- Where: `Rule.hs:40-72`, `Rule.hs:111-146`, `Formatter/Format.hs:43-88`,
  `Config/Commandline.hs:150-170, 262-285`.
- Upheld: by hand.
- If broken: a value prints under a name it can't be read back from, or is unreadable
  from one source (CLI vs YAML vs env) but readable from another.
- Status: **Encoded for severities and output formats.** `readMaybeSeverity` is now defined from `readEitherSeverity`; `OutputFormat` derives `Bounded, Enum`, has a single `outputFormatName` table, and both `Pretty` and `readMaybeOutputFormat` are derived from it (parse∘print is the identity by construction). **Not encoded:** `LabelType` (YAML-facing, table has an extra `""` alias) and the `completeWith`/help text strings in `Commandline.hs` (see B3).

### I6 – `Ord CheckFailure` is by line only, and two rules plus the final sort depend on that
`instance Ord CheckFailure` compares only `line`, while derived `Eq` compares all fields.
`DL3049` and `DL3057` build a `Set CheckFailure` (`Set.map markFail b`), so failures of the
same line collapse into one and come out ordered by line; `Result`s are sorted with
`Seq.unstableSort`, so the relative order of failures on one line is a by-product of rule
order plus the sort algorithm.
- Where: `Rule.hs:95-96`, `Rule/DL3049.hs:48`, `Rule/DL3057.hs:44`, `Formatter/Format.hs:101`.
- Upheld: nothing but the instance itself (no comment).
- If broken: removing/"fixing" the instance changes dedup and output order (I tried removing it: it
  does not compile, which is how the dependency was found; making it total would change results).
- Status: **Not encoded.** The dependency is real and load-bearing (see above); I only documented it with a comment on the instance. A newtype wrapper for "line-keyed failure" would change `Failures` everywhere.

### I7 – `Result` is either a parse error or a list of checks, never both
`toResult` builds `errors` non-empty XOR `checks` non-empty. `Main.noFailure` and all
formatters assume it (e.g. clause 3 of `noFailure` treats any error as failure regardless of checks).
- Where: `Formatter/Format.hs:91-101`, `app/Main.hs:25-29`, formatters.
- Upheld: only `toResult` constructs it (but the constructor is public and tests build it).
- If broken: a result with both would print both and exit non-zero.
- Status: **Not encoded.** `Result` is a public positional constructor used by tests (`Result "<string>" mempty (Seq.fromList ..)`), so turning it into `Either`/a sum type would require changing test expectations/construction.

### I8 – The list of files is non-empty and `lint` returns one result per input, in order
`lintIO` uses `NonEmpty.fromList` on the result of `lint` (needs same length as input,
which is non-empty); `Main.runLint` uses `NonEmpty.fromList $ dockerfiles cmd`, which
only works because `execute` handles `dockerfiles = []` in an earlier clause.
- Where: `Lint.hs:34`, `app/Main.hs:48, 56-60`.
- Upheld: order of clauses in `execute`; `lint` preserving length (a list comprehension + `parList`).
- If broken: runtime `NonEmpty.fromList: empty list` crash.
- Status: **Encoded.** `lint` is now `Traversable t => … t (Text, Either Error Dockerfile) -> t (Result …)` (using `parTraversable`), `lintIO` maps over the `NonEmpty` directly, so no `NonEmpty.fromList` is left in `Lint.hs`. In `app/Main.hs`, `execute` uses `NonEmpty.nonEmpty` and `runLint` now takes a `NonEmpty FilePath`; the clause-order dependency is gone. (List callers of `lint` still compile.)

### I9 – Stage-level ignore lookup relies on a non-empty, ascending key list
`stageIgnores` builds `0 : [keys < line]` and takes `last`; correct only because `0`
is always present (so `last` is total) and `SMap.keys` is ascending (so `last` is the
nearest preceding stage start).
- Where: `Process.hs:114-120`.
- Upheld: knowledge of `Data.IntMap.keys` ordering.
- If broken: crash on empty list (not possible today) or the wrong stage's ignores applied.
- Status: **Encoded.** `stageIgnores` uses `IntMap.lookupLT line`, which is total and states "nearest earlier stage start" directly; no `last`, no sentinel `0`.

### I10 – Ignore-pragma rule lists are non-empty
`ruleList` uses `sepBy1`, so every successful parse yields at least one rule; the `Maybe [Text]`
return type and the `Just ignores@(_ : _)` patterns re-check what the parser already guarantees.
- Where: `Pragma.hs:27, 36, 49, 84`; `Rule/DL1001.hs:17`.
- Upheld: parser combinator choice (`sepBy1`) + defensive patterns.
- If broken: (changing `sepBy1` to `sepBy`) empty pragmas silently become no-ops in `Pragma`
  but would count as "inline pragma" for DL1001.
- Status: **Encoded.** `parseIgnorePragma`, `parseStageIgnorePragma`, `parseGlobalIgnorePragma` (and the internal `ruleList`) now return `NonEmpty Text`; the redundant `ignores@(_ : _)` patterns are gone. `ruleList` is written as `first : many rest` so the guarantee is in its type, not in the name `sepBy1`.

### I11 – Pragma line keys: a pragma applies to the *next line*, stage pragmas to the stage that starts on that line
`ignored` and `stageIgnored` key comments at `line + 1`, and `stageIgnored` additionally keys every
`FROM` at its own line with an empty set unless a pragma already put one there. `Process.run`
then reads "greatest key strictly below the failure's line".
- Where: `Pragma.hs:22-41`, `Process.hs:100-120`.
- Upheld: implicit protocol between two modules, `Map.lookup` before `insert`.
- If broken: ignores leak into or miss the neighbouring stage.
- Status: **Not encoded.** It is a protocol between two folds and an `IntMap` keyed by `Int`; encoding it would need a `Stage`/`Line` newtype layer in `Pragma`/`Process` and the `Linenumber` alias (`Int`) from the docker-parse package, for little gain. Documented here only.

### I12 – Stateful rules: `Empty` means "no FROM seen yet" and every transition must handle it
Fourteen rules use `data Acc = Acc … | Empty`; each transition function has to
handle `Empty` explicitly, with slightly different meaning each time (DL3009/DL3060 invent a
placeholder `scratch` image, DL3066 invents stage line 0, DL3042/DL3045 use `Stage None`
inside `ONBUILD`, which gets a fresh state because `onbuild` runs a separate fold).
- Where: `Rule/DL3002, 3009, 3010, 3022, 3033, 3041, 3042, 3045, 3049, 3057, 3059, 3060, 3066, Shellcheck`.
- Upheld: hand-written pairs of clauses; `-Wall` catches only a *missing* clause.
- If broken: wrong or missing failures for Dockerfiles without `FROM` and for `ONBUILD`.
- Status: **Not encoded.** 14 rules would need to be re-modelled (a `Maybe`-wrapped state or a shared "stage tracking" abstraction), each with subtly different `Empty` semantics. High churn and a real risk of behaviour change; the biggest remaining refactoring opportunity (`DL3042` and `DL3045` also duplicate `Stage` and `rememberStage`).

### I13 – Rule clause order matters
Guards/clauses are evaluated top to bottom and the order encodes meaning:
`DL4006.check` (the `Shell` clause before the `Run` clause with `pipefail = False`),
`DL3042.check` (early `Just True` stage lookup first), `DL3059.check`,
`DL3023`, `DL3022`, `Formatter.zipWithDef` (the single-element clauses must precede the
general ones, otherwise an extra default `(path, format)` pair would be appended at the end),
`Main.exitProgram` (Codeclimate/Codacy always exit 0 before the threshold check).
- Where: `Rule/DL4006.hs:30-36`, `Rule/DL3042.hs:36-42`, `Rule/DL3059.hs:25-33`,
  `Formatter.hs:61-68`, `app/Main.hs:35-41`.
- Upheld: by order of clauses.
- If broken: different findings / different output files / different exit code.
- Status: **Not encoded.** Clause order is inherent to these functions; rewriting them to be order-independent would change code that is currently easy to read. Listed so reviewers know not to reorder.

### I14 – Failures are only added in the "done" callback for `veryCustomRule`s that never add them in `step`
`DL3010.check _ _ (From _) = emptyState Empty` throws away the *whole* `State`, including
`failures`. This is only safe because DL3010 never calls `addFail` in its step.
- Where: `Rule/DL3010.hs:27`; `Rule.hs:216-226` (`veryCustomRule`).
- Upheld: by what DL3010 currently does.
- If broken: adding an `addFail` in `step` would lose failures at the next `FROM`.
- Status: **Not encoded.** Fixing requires deciding what DL3010 should do (see B2). Behaviour must not change.

### I15 – `Command.flags` is derived from `Command.arguments`, ids are source-ordered
`flags` must only contain parts whose `partId` also occurs in `arguments` (it is built by
`getAllFlags`); `getArgsNoFlags`, `getFlagArg`, `dropFlagArg` join the two by `partId`.
`getValueId` additionally assumes ShellCheck assigns increasing `Id`s in source order
(the value of a flag is "the next argument id") and uses `maxBound` as "none" sentinel.
- Where: `Shell.hs:44-48, 231-241, 262-312`.
- Upheld: only `parseShell` builds `Command`s in production (constructor is public; tests build it).
- If broken: wrong flag/argument pairing, e.g. `--no-install-recommends` swallowing a package name.
- Status: **Partly encoded.** `getValueId` now returns `Maybe Int` instead of a `maxBound` sentinel, and `getFlagArg`/`dropFlagArg` use `Just`-patterns. **Not encoded:** the `flags ⊆ arguments` relation and ShellCheck id ordering; `Command` has a public constructor that `ShellSpec` builds directly with hand-chosen ids.

### I16 – `ParsedShell`'s three fields describe the same text; parse and check use different shells
`original`, `parsed`, `presentCommands` must stay consistent. `parseShell` always parses as
`#!/bin/bash` regardless of `SHELL`; `shellcheck` re-parses with the real shell. Non-POSIX
shell detection is done in two different ways (`isInfixOf` in `Shell.shellcheck`,
`isPrefixOf` in `DL4006.isNonPosixShell`) against one list `nonPosixShells`.
- Where: `Shell.hs:35-40, 85-112, 139-160`, `Rule/DL4006.hs:38-39`.
- Upheld: by `parseShell` being the only producer.
- If broken: rules and ShellCheck disagree on what commands exist.
- Status: **Not encoded.** `ParsedShell`/`Command` constructors are public and pattern-matched in `DL4006` and tests; a smart constructor would change those.

### I17 – Partial functions guarded by an earlier check
- `Shell.shellBasename = last . Text.splitOn "/"` (`Shell.hs:122`): total only because `splitOn` never returns `[]`.
- `Shell.getAllFlags` uses `Text.tail` after an `isPrefixOf "-"` test (`Shell.hs:272`).
- `DL3042.pipNoCacheDirSet` uses `fromJust` after `isNothing`/`isJust` tests (`Rule/DL3042.hs:118-121`).
- `DL3021.endsWithSlash` uses `Text.last` after `Text.null` on a *different* text than the one it
  is applied to (see Suspected bugs).
- Upheld: nearby guard; **If broken:** runtime `error`.
- Status: **Encoded** for three of the four: `shellBasename` uses `Text.takeWhileEnd (/= '/')` (same result, total); `getAllFlags` uses `Text.stripPrefix "-"` instead of `isPrefixOf` + `Text.tail`; `pipNoCacheDirSet` uses one `case` on `lookup` and `Set.member` instead of `isNothing`/`isJust`/`fromJust`. **Not changed:** `DL3021.endsWithSlash` — fixing it would alter behaviour (B1).

### I18 – Configuration records are built positionally in several places that must agree
`Configuration` (14 fields) and `PartialConfiguration` (14 fields) are constructed
positionally in `def`, `applyPartialConfiguration`, `Semigroup`/`Monoid PartialConfiguration`,
`Commandline.parseConfiguration` and `Environment.getConfigFromEnvironment`. Five fields are
`[RuleCode]` and three are `Maybe Bool`, so swapping two compiles.
- Where: `Config/Configuration.hs:44-76, 150-185`, `Config/Commandline.hs:96-112`,
  `Config/Environment.hs:18-32`.
- Upheld: by hand and the integration/config tests.
- If broken: e.g. `--warning` rules applied as errors.
- Status: **Partly encoded.** `def`, `applyPartialConfiguration`, and `Semigroup`/`Monoid PartialConfiguration` in `Configuration.hs` now use record syntax, so field order / swapped same-typed fields can no longer compile silently there. **Not encoded:** `Commandline.parseConfiguration` and `Environment.getConfigFromEnvironment` still build `PartialConfiguration` positionally through `<$>/<*>` (record syntax would need `ApplicativeDo` or an intermediate record per parser).

### I19 – Precedence of configuration sources is encoded in operator choice and fold order
`env <> file <> commandline`; for `Maybe` fields the right operand wins (`b <|> a`), for lists
and maps they concatenate. `DLSeverity`/`OutputFormat` have "last wins" semigroups whose
`mempty` is *not* a right identity (`x <> mempty = mempty`), so they are not lawful monoids.
`fixSeverity` composes `makeSeverity` Error ∘ Warning ∘ Info ∘ Style, so if a rule is in several
override lists the **highest severity wins**, then `ignoreRules` filter.
- Where: `Config/Configuration.hs:150-168`, `app/Main.hs:76-82`, `Rule.hs:59-61`,
  `Formatter/Format.hs:55-59`, `Lint.hs:70-76`.
- Upheld: by order.
- If broken: config files override the command line (or vice versa).
- Status: **Not encoded.** The precedence is the semantics of `<>` on `PartialConfiguration`; made explicit by the record-syntax rewrite above, but nothing in the types says "right wins". Lawless monoid instances are listed as B5.

### I20 – `"-"` is the stdin / stdout sentinel
A file named `"-"` is read from stdin (`Lint.parseFile`), an output path `"-"` is stdout
(`Formatter.write`), and the same string is the default path in `zipWithDef`.
- Where: `Lint.hs:37-39`, `Formatter.hs:55-59, 61`.
- Upheld: string comparison. **If broken:** a real file named `-` can't be linted / written.
- Status: **Not encoded.** A `Stdio | Path FilePath` type would need `Lint.parseFile`, `Formatter.write` and the public `write`/`lintIO` signatures (used by tests via `write`) to change.

### I21 – `fixSeverity`/`Process.run` run *after* all rules, and `CheckFailure.line` must be an instruction line
Pragmas, stage pragmas and severity overrides are matched by `(code, line)`; rules must report
`line` of the instruction they are looking at. Shellcheck failures use the RUN line; DL3009/3010/3060 report
the line remembered earlier.
- Where: `Process.hs:100-120`, `Rule.hs:182-198` (`withLineNumber`), `Rule/DL3009.hs:45-54`.
- Upheld: convention. **If broken:** ignore pragmas do not match.
- Status: **Not encoded.** Convention between independent modules; no type-level hook short of a `Line` newtype (see I11).

## Suspected bugs

Not fixed (task rules); each has an input.

### B1 – DL3021 crashes on an empty quoted target
`endsWithSlash` checks `Text.null t` but then applies `Text.last` to `dropQuotes t`, which is empty for `""`.
```
FROM x
COPY a b ""
```
`hadolint` aborts with `Data.Text.last: empty input` (exit 1, no report).
`Rule/DL3021.hs:22`.

### B2 – DL3010 drops findings of every stage but the last
`check _ _ (From _) = emptyState Empty` resets the state at each `FROM`, and failures are only
produced at the end from the last stage's state.
```
FROM debian:1
COPY a.tar /a.tar
RUN tar -xf /a.tar
FROM debian:1
RUN true
```
No DL3010 is reported, but with the second stage deleted DL3010 is reported on line 2.
`Rule/DL3010.hs:27, 31-35`.

### B3 – Shell completion list for `--format` lacks `gnu`
`readMaybeOutputFormat` accepts `gnu` but `completeWith` omits it (`Config/Commandline.hs:155-166`).
Cosmetic.

### B4 – Non-POSIX shell detection inconsistent between DL4006 and ShellCheck wrapper
`Shell.shellcheck` skips ShellCheck if the shell string *contains* `pwsh|powershell|cmd`;
`DL4006` treats the shell as non-POSIX only if the `SHELL` script text *starts with* one of them
(`Shell.hs:90`, `Rule/DL4006.hs:38-39`). `SHELL ["C:\\Windows\\System32\\cmd.exe", "/S", "/C"]`
is skipped by ShellCheck but not considered by DL4006.

### B5 – `DLSeverity`/`OutputFormat` `Semigroup`+`Monoid` break the monoid identity law
`mempty <> x = x` but `x <> mempty = mempty` (`Rule.hs:59-61`, `Formatter/Format.hs:55-59`).
No observable effect today since they are only combined inside `Maybe`/lists.
