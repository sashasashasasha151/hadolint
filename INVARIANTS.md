# Invariants in hadolint

Line numbers refer to the code *after* the encoding step (step 2). Each entry
ends with **Encoded** or **Not encoded**. The build and all 809 unit tests pass.

## Invariants

### I1 — Severity names: parsing and printing must agree
`readEitherSeverity`, `readMaybeSeverity` and `Pretty DLSeverity` each listed the
names by hand (plus the `none` alias for `ignore`); a new constructor or a
renamed name could update one and not the others.
- Where: `src/Hadolint/Rule.hs:44-62` (and the Pretty instance just below).
- Upheld by: three hand-written tables.
- If broken: config/CLI accepts a name that is printed differently, or rejects a name that is printed (`--verbose` output).
- **Encoded:** `DLSeverity` now derives `Enum, Bounded`; `severityName` is the one table. `readMaybeSeverity` looks names up in `[minBound..maxBound]` (plus the `none` alias), `readEitherSeverity` is defined from it, `Pretty` uses `severityName`.

### I2 — Label type names: parsing and printing must agree
Same shape as I1 for `LabelType` (`readEitherLabelType` vs `Pretty LabelType`, with `""` meaning `text`).
- Where: `src/Hadolint/Rule.hs:105-150`.
- **Encoded:** `LabelType` derives `Enum, Bounded`; `labelTypeName` is the single table used by both directions.

### I3 — Output format names: parsing and printing must agree
- Where: `src/Hadolint/Formatter/Format.hs:36-75` (`outputFormatName`, `readMaybeOutputFormat`, Pretty).
- If broken: a format that can be printed in `--verbose` but not selected, or vice versa.
- **Encoded:** `OutputFormat` derives `Enum, Bounded`; `outputFormatName` is the single table; reading is a lookup over all constructors.
- Remaining (not encodable cheaply): the `completeWith` list and the `--format` help text in `Commandline.hs:181-196` are separate hand-written lists; see Suspected bugs S3.

### I4 — Severity order is meaningful
`DLSeverity`'s derived `Ord` is "most severe first" (`Error < Warning < Info < Style < Ignore`). `noFailure` in `app/Main.hs:26-29` uses `severity <= cutoff` to mean "at least as severe as the threshold".
- Upheld by: constructor declaration order only.
- If broken: reordering constructors silently changes exit codes.
- **Not encoded:** the order *is* the type's meaning; an `Ord` instance written out by hand would be the same convention in more code. A comment on the declaration (`Rule.hs:16-20`) now states the constraint.

### I5 — Failures reaching the formatters never have severity `DLIgnoreC`
`fixSeverity` drops `DLIgnoreC` failures (`Lint.hs`, `ignoreFilter`). `severityText` returns `""` for `DLIgnoreC` and `Sarif.toSeverity`/others fold it into a default branch.
- Where: `src/Hadolint/Lint.hs:84-87`, `Formatter/Format.hs:103-110`, `Formatter/TTY.hs:56`, `Formatter/Sarif.hs:159-162`.
- If broken: a rule with no severity text printed to users (e.g. an empty level in JSON).
- **Not encoded:** it would need a second severity type (or a phantom parameter on `CheckFailure`) threaded through all rules, formatters and the public `Hadolint` API (`CheckFailure(..)` is re-exported) for a one-line filter. `Hadolint.Process.run` (which is public) legitimately returns `DLIgnoreC` failures (e.g. DL3057 is defined with `DLIgnoreC`, so it is off unless overridden).

### I6 — Failure order is the registration order of the rules, then a sort by line
Output order = concatenation of each rule's failures in the order of `<>` in `Process.failures`, then `Seq.unstableSort` by line only in `toResult`.
- Where: `src/Hadolint/Process.hs:121-190` (registration list), `Formatter/Format.hs:toResult`, `Rule.hs` (`instance Ord CheckFailure`, compares only `line`).
- If broken: reordering the `<>` chain, changing `Ord CheckFailure`, or replacing the sort changes the order of same-line messages (which the task requires to stay identical).
- **Not encoded:** it is an ordering policy, not a shape; no type can express it without making ordering explicit in every rule. Documented here (and see S1).

### I7 — Every rule module is registered, exposed, and its `code` matches its module name
`Hadolint.Rule.DLxxxx` must define `code = "DLxxxx"`, appear in `Process.failures`, and be in `hadolint.cabal` `exposed-modules`.
- Where: `src/Hadolint/Process.hs:6-85, 121-190`, `hadolint.cabal`, each `src/Hadolint/Rule/DL*.hs`.
- Upheld by: convention. Checked by hand/script at this commit: all consistent.
- If broken: a rule silently never runs, or reports under another code (and `--ignore`/override would not match).
- **Not encoded:** the rules take different arguments (`labelSchema`, `allowedRegistries`, ...), so a uniform registry table would need a wrapper type with little gain; the cabal list cannot be checked by the compiler anyway (no new dependencies/TH allowed).

### I8 — A rule that wants ONBUILD coverage must combine itself with `onbuild`
About 32 rule modules write `rule = x <> onbuild x`; others (e.g. DL3057, DL3002) deliberately do not.
- Where: `src/Hadolint/Rule.hs` (`onbuild`), e.g. `Rule/DL3009.hs:22`, `Rule/DL4001.hs`, `Rule/DL4005.hs`.
- If broken: ONBUILD-wrapped instructions are skipped (or double-checked) without any error.
- **Not encoded:** whether a rule wants it is a per-rule decision, not an invariant of the type; a helper would only rename the idiom.

### I9 — Stateful rules: `Empty` accumulator means "no `FROM` seen yet"; the instruction stream is in file order
Many rules use `data Acc = Acc … | Empty` and every helper handles `Empty` separately (some return `Empty` unchanged, others fabricate a stage; e.g. `markFailures` ignores `Empty`). Several rules also assume instructions arrive in ascending line order (pragma maps in `Pragma.stageIgnored` insert an empty entry on `From` only if no pragma was inserted for that line first).
- Where: `Rule/DL3002.hs, DL3009.hs, DL3010.hs, DL3022.hs, DL3033.hs, DL3041.hs, DL3042.hs, DL3045.hs, DL3049.hs, DL3051.hs, DL3057.hs, DL3059.hs, DL3060.hs, DL3066.hs, Shellcheck.hs`; `Pragma.hs:33-41`.
- If broken: instructions before the first `FROM` (invalid Dockerfiles that still get linted, and `ONBUILD`) are handled inconsistently.
- **Not encoded:** replacing `Empty` by `Maybe` or a smart type would touch ~15 rules and not change their semantics; the cases differ per rule on purpose to preserve current output. The one genuinely duplicated placeholder (see I10) was shared.

### I10 — The "pretend there is a base image" placeholder is defined once
DL3009 and DL3060 each had their own copy of a `scratch` `BaseImage` (`emptyImage` / `scratch`) that had to stay identical.
- **Encoded:** `Hadolint.Rule.placeholderImage` (`Rule.hs:end of file`), used by `Rule/DL3009.hs` and `Rule/DL3060.hs`.

### I11 — Configuration / PartialConfiguration have 14 fields that must be wired in the same order
`Configuration`, `PartialConfiguration`, `applyPartialConfiguration`, `def`, `Semigroup`/`Monoid PartialConfiguration`, `getConfigFromEnvironment`, `parseCommandline` all listed fields positionally. Five fields share the type `[RuleCode]` (error/warning/info/style/ignore), so swapping two positions compiled and silently changed behaviour.
- Where: `src/Hadolint/Config/Configuration.hs`, `Config/Environment.hs:20-36`, `Config/Commandline.hs:99-114`.
- **Encoded (partly):** `def`, `applyPartialConfiguration`, `<>` and `mempty` now use record syntax so each field is bound by name. **Not encoded:** the two `Applicative` pipelines in `Environment.hs` and `Commandline.hs` stay positional because each argument is an effectful parser; naming them would need a larger rewrite (or per-severity newtypes through the public API).

### I12 — Config precedence: environment < config file < command line; "later wins" for options, lists are appended
Each `Maybe` field in `<>` must be `b <|> a` (right wins). `failureThreshold` relied on `Semigroup DLSeverity` being "right wins" via `Maybe`'s lifted `<>`.
- Where: `Config/Configuration.hs` (Semigroup instance), `app/Main.hs:75-83`.
- **Encoded:** `partialFailureThreshold` now uses the same explicit `b <|> a` as the other options, so it no longer depends on the odd `instance Semigroup DLSeverity` (`_ <> s = s`, `mempty = DLIgnoreC` while `def = DLInfoC`). The precedence order in `Main.main` is **Not encoded** (it is the `<>` chain).

### I13 — `lintIO` returns exactly one result per input file, and is only given a non-empty list
`NonEmpty.fromList (lint …)` and `NonEmpty.fromList $ dockerfiles cmd` (in Main) were partial: they relied on `lint` preserving length and on the "no Dockerfile" check running first in `execute`.
- Where: `src/Hadolint/Lint.hs:28-66`, `app/Main.hs:45-62`.
- **Encoded:** `lintIO` maps over the `NonEmpty` directly via the new `lintNonEmpty` (parallel over any `Traversable`), no `fromList`; `lint` (public list API) shares `lintOne`. In `Main`, `execute` uses `NonEmpty.nonEmpty` and passes the `NonEmpty` to `runLint`, so the empty case cannot reach it.

### I14 — Stage-ignore lookup needs a base key
`stageIgnores` built `0 : keys` and took `last`, relying on the list being non-empty and ascending.
- Where: `src/Hadolint/Process.hs:107-112`.
- **Encoded:** replaced by `IntMap.lookupLT line stageIgnored` (greatest key strictly below the line), same result, no `last`.

### I15 — `fromJust` guarded by `isJust`
`pipNoCacheDirSet` called `fromJust` after `isJust` checks on a value that was already known to be present.
- Where: `src/Hadolint/Rule/DL3042.hs:115-120`.
- **Encoded:** one `case lookup … of`, no partial functions; the import is gone.

### I16 — `ParsedShell` fields are consistent with each other
`ParsedShell { original, parsed, presentCommands }`: `presentCommands` must be derived from `parsed`, which must be the parse of `original`. Only `parseShell` should build one, but the constructor is exported and rules pattern match on it positionally (`DL4006.hs:44`, `Shellcheck.hs`).
- Where: `src/Hadolint/Shell.hs:36-48, 140-160`.
- **Not encoded:** hiding the constructor means changing pattern matches in rules and tests for modest gain.

### I17 — Parsed-shell helpers assume ShellCheck token ids increase in source order
`getValueId` picks the smallest part id greater than the flag's id (`maxBound` if none) to find the flag's value; flags from a cluster (`-xvf`) share the id of their argument. `getAllFlags` calls `Text.tail` on text known to start with `-` and not equal `-`; `shellBasename` uses `last` on `splitOn` (never empty).
- Where: `src/Hadolint/Shell.hs:122, 265-310`.
- **Not encoded:** relies on a third-party library's id allocation; the partial calls are provably safe from the guards next to them, and rewriting them adds noise.

### I18 — The two shell parses use different shebang lines
`parseShell` prepends `#!/bin/bash` for parsing; `shellcheck` prepends the *configured* shell for linting and skips non-POSIX shells by substring match on the shell name and by shebang prefix on the script.
- Where: `src/Hadolint/Shell.hs:92-112, 138-150`.
- **Not encoded:** behavioural convention; no type distinguishes "parse shell" from "lint shell".

### I19 — Severity overrides: precedence when a rule is in several lists
`correctSeverity` composes `error ∘ warning ∘ info ∘ style`, so a code listed in several override lists gets the first applicable of error > warning > info > style. Overrides apply to ShellCheck codes too (`SCxxxx` are `RuleCode`s with no validation).
- Where: `src/Hadolint/Lint.hs:70-78`, `Rule.hs` (`RuleCode`).
- **Not encoded:** `RuleCode` intentionally accepts any text (users may name ShellCheck or unknown rules); the composition order is a policy.

### I20 — Output files and formats are paired positionally
`write` zips `--output` paths with `--format`s; missing sides default to `"-"`/TTY; one-sided leftovers are paired with the default. `zipWithDef` relies on its clause order (the `[f]`/`[p]` single-element clauses must come before the recursive ones to terminate).
- Where: `src/Hadolint/Formatter.hs:57-68`.
- **Not encoded:** pure function covered by clause order; a `Zip`-like type would not make it clearer.

### I21 — Exit-code policy depends on the format list
`exitProgram` succeeds unconditionally if `noFail`, if `CodeclimateJson` or `Codacy` is among the formats, else if every result has no parse error and no failure at or above the threshold.
- Where: `app/Main.hs:24-40`.
- **Not encoded:** a policy; see S2.

### I22 — Rules are folds that share one traversal; `State.state` is private to the rule
`Rule args = Fold (InstructionPos args) Failures`; `customRule` returns `failures` of the final state only, while `veryCustomRule` callbacks are responsible for returning the accumulated failures (`markFailures` must include `fails`; several do `Set.foldl' (Seq.|>) fails …`).
- Where: `src/Hadolint/Rule.hs:204-240`; `Rule/DL3002.hs:35`, `DL3009.hs:44`, `DL3010.hs:48`, …
- If broken: a `veryCustomRule` finishing function that forgets `fails` drops the failures found during the pass.
- **Not encoded:** would need a different `veryCustomRule` signature (finisher returning only *additional* failures); touches ~12 rules for a uniform, easily reviewed pattern.

## Suspected bugs (not fixed)

### S1 — `Ord CheckFailure` compares only `line`, `Eq` compares everything; failures are sorted with `unstableSort`
`instance Ord CheckFailure` (`Rule.hs`) is inconsistent with the derived `Eq`, and `toResult` uses `Seq.unstableSort`. Order of two failures on the same line is therefore unspecified by the contract and only deterministic by the current algorithm. Not a visible bug today, but fragile (see I6).

### S2 — `GitLabCodeclimateJson` does not get the "always exit 0" treatment of `CodeclimateJson`
`app/Main.hs:35-37` exits 0 for `CodeclimateJson` and `Codacy` only. `hadolint -f gitlab_codeclimate Dockerfile` with findings exits 1. May be intentional; looks like an omission.
Reproduce: `printf 'FROM ubuntu\n' > Dockerfile; hadolint -f codeclimate Dockerfile; echo $?` (0) vs `-f gitlab_codeclimate` (1).

### S3 — `--format` completion list omits `gnu`
`Commandline.hs` `completeWith [...]` for `--format` (and the help text's list) lacks `gnu`, which `readMaybeOutputFormat` accepts. (The `--failure-threshold` list is complete.)

### S4 — `--ignore` help says the config-file list is ignored, but lists are concatenated
`Commandline.hs` help: "If present, the ignore list in the config file is ignored", while `Semigroup PartialConfiguration` appends `partialIgnoreRules`. Reproduce: config file with `ignored: [DL3006]` and `--ignore DL3008` — both are ignored.

### S5 — Environment parsing silently drops invalid values; config-file and CLI reject them
`HADOLINT_FORMAT` entries that are not formats, `HADOLINT_REQUIRE_LABELS` entries with a bad type, and an invalid `HADOLINT_FAILURE_THRESHOLD` are silently ignored (`Environment.hs:getFormat, labelSchemaFromText, getFailureThreshold`), whereas `-t bogus` is an error. Example: `HADOLINT_FAILURE_THRESHOLD=bogus hadolint Dockerfile` runs with the default threshold.

### S6 — `RuleCode`s in `Environment` are created by `coerce` from untrimmed text
`HADOLINT_IGNORE="DL3006, DL3008"` yields the code `" DL3008"` (leading space), which never matches. Same for `HADOLINT_TRUSTED_REGISTRIES` and `HADOLINT_OVERRIDE_*`.
