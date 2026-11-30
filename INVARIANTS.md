# Invariants in hadolint

Line numbers refer to the code *before* the Step 2 changes (see the
"Encoded" notes for what moved). Every entry ends with `Encoded` or `Not encoded`.
Behaviour was checked by diffing the output and exit code of all formatters
on several Dockerfiles/configs before and after, and the full test suite (809 examples) passes.

## Invariants

### I1 — The list of Dockerfiles to lint is non-empty
- **Where:** `app/Main.hs:48` (`NonEmpty.fromList $ dockerfiles cmd`), `app/Main.hs:58-59` (the `dockerfiles = []` clause of `execute`), `src/Hadolint/Lint.hs:34` (`NonEmpty.fromList (lint ...)`), `src/Hadolint/Config/Commandline.hs:45,72` (`dockerfiles :: [String]`, parsed with `many`).
- **Upheld today:** `execute` checks `dockerfiles = []` before calling `runLint`; clause order is the only thing that makes `fromList` safe. `lintIO` relies on `lint` returning as many results as it was given inputs.
- **If broken:** `NonEmpty.fromList: empty list` crash instead of the "Please provide a Dockerfile" message.
- **Encoded:** `Main.execute` now does `NonEmpty.nonEmpty (dockerfiles cmd)` and `runLint` takes a `NonEmpty FilePath`, so the check and the use cannot be separated. `Lint.lint` is now `Traversable t => ... t input -> t result` (using `parTraversable`), so `lintIO` maps `NonEmpty` to `NonEmpty` with no `fromList`. `CommandlineConfig.dockerfiles` stays `[String]` because optparse's `many` produces a list and tests construct it.

### I2 — `stageIgnores` always has a non-empty candidate list
- **Where:** `src/Hadolint/Process.hs:116-120` (`last ls` with `ls = 0:[...]`).
- **Upheld today:** the list is built by consing `0` in front, so `last` is safe; nothing says so in the types.
- **If broken:** `last: empty list` exception while filtering failures.
- **Encoded:** `stageIgnores` uses `IntMap.lookupLT line`, which returns a `Maybe` and has no partial `last`.

### I3 — `shellBasename` only calls `last` on the result of `splitOn`
- **Where:** `src/Hadolint/Shell.hs:122`.
- **Upheld today:** `Text.splitOn` never returns `[]` (documented by `text`, not by its type).
- **If broken:** exception in DL4006 for any `SHELL`/`RUN`.
- **Encoded:** `shellBasename = Text.takeWhileEnd (/= '/')`; total, same result.

### I4 — `getAllFlags` only takes `Text.tail` of an argument that starts with `-` and is not `-`
- **Where:** `src/Hadolint/Shell.hs:268-273`.
- **Upheld today:** pattern-guard order: `arg == "--" || arg == "-"` is tested first, then `"--"` prefix, then `"-"` prefix.
- **If broken:** reordering the guards would feed `Text.tail ""`, which throws.
- **Encoded:** the `-` clause is now `Just ('-', short) <- Text.uncons arg`, so the tail is obtained by the pattern itself rather than by `Text.tail` after a prefix test.

### I5 — `DL3021` calls `Text.last` only on non-empty text
- **Where:** `src/Hadolint/Rule/DL3021.hs:22`.
- **Upheld today:** `not (Text.null t) &&` short-circuits in front of `Text.last`. (It tests `t` but takes `last` of `dropQuotes t`; see S3.)
- **If broken:** exception.
- **Not encoded:** replacing `Text.last` with a total function would change behaviour (the crash in S3 would turn into a result), which the task forbids. Left as is and reported as S3.

### I6 — `fromJust` in `DL3042.pipNoCacheDirSet` is guarded by `isJust`
- **Where:** `src/Hadolint/Rule/DL3042.hs:115-122`.
- **Upheld today:** `isJust val && fromJust val ...` on the same line, plus an earlier `isNothing` guard; three separate lookups of the same key.
- **If broken:** `fromJust: Nothing` exception.
- **Encoded:** `pipNoCacheDirSet` is a single `case lookup ...`; `fromJust`/`isJust`/`isNothing` are gone.

### I7 — `getValueId` returns `maxBound` as a "no value" sentinel
- **Where:** `src/Hadolint/Shell.hs:310-311`, consumers `dropFlagArg` (`:296-307`) and `getFlagArg` (`:307`).
- **Upheld today:** the sentinel is never the `partId` of a real argument, so `Set.member` on it is False.
- **If broken:** a flag without a value would match an argument whose id is `maxBound` (or a future caller could treat `maxBound` as a real id).
- **Encoded:** `getValueId` returns `Maybe Int`; callers use `mapMaybe`. No sentinel remains.

### I8 — `DLSeverity` constructor order is semantically significant
- **Where:** `src/Hadolint/Rule.hs:19-26` (`deriving Ord`), used by `app/Main.hs:31` (`severity f <= cutoff`) and `--failure-threshold`.
- **Upheld today:** constructors are declared from most to least severe, `DLIgnoreC` last. Nothing but the declaration order says so.
- **If broken:** the exit code and `--failure-threshold` semantic silently change.
- **Not encoded:** the ordering is what the comparison needs; a separate rank function would duplicate it. Added a comment on `DLSeverity` stating the constraint.

### I9 — "Ignore" severity is never shown, and is filtered in exactly one place
- **Where:** filter at `src/Hadolint/Lint.hs:87` (`severity /= DLIgnoreC`); formatters that map `DLIgnoreC` to `""`/default through `_` wildcards: `Formatter/Format.hs:105-110`, `Formatter/Codeclimate.hs:105-111`, `Formatter/TTY.hs:50-56`, `Formatter/Sarif.hs:159-163`, `Formatter/SonarQube.hs:98-106`, `Rule/Shellcheck.hs:208-216`.
- **Upheld today:** `fixSeverity` runs before formatters; formatters use catch-all clauses so adding a constructor compiles silently and lands in an arbitrary default.
- **If broken:** a new severity would be rendered with a wrong label (e.g. `""`, `note`, `CODE_SMELL`) with no compiler warning.
- **Encoded (partly):** all catch-all `_` clauses on severities (`Format.severityText`, `Codeclimate.severityText`, `TTY.colorizedSeverity`, `Sarif.toSeverity`, `SonarQube.toType/toSeverity`, `Shellcheck.getDLSeverity` over ShellCheck's `Severity`) now list every constructor, so a new severity is a `-Wincomplete-patterns` warning at each site. **Not encoded:** that `DLIgnoreC` is dropped before formatting stays a runtime filter in `Lint.fixSeverity`.

### I10 — Field order of `Configuration` / `PartialConfiguration` must agree across five hand-written positional definitions
- **Where:** `Config/Configuration.hs:40-56` (`def`), `:58-74` (`applyPartialConfiguration`), `:158-177` (`<>` of `PartialConfiguration`, `a1..a14`), `:179-196` (`mempty`), `Config/Environment.hs:15-31` (applicative order must match field order), `Config/Commandline.hs` (`parseConfiguration`).
- **Upheld today:** by counting and by convention. Five consecutive `[RuleCode]` fields (error/warning/info/style/ignore) and three `Maybe Bool` fields have identical types, so a swap compiles.
- **If broken:** e.g. `HADOLINT_OVERRIDE_ERROR` silently becomes the info list; wrong merge semantic (append vs. last-wins) applied to the wrong field.
- **Encoded:** `def`, `applyPartialConfiguration`, `<>` and `mempty` for `PartialConfiguration`, `Environment.getConfigFromEnvironment` and `Commandline.parseConfiguration` now use record syntax / named bindings (the commandline one with `ApplicativeDo`, evaluation order of the parsers is unchanged). Swapping two same-typed fields is now impossible, and omitting a field is an error under `StrictData`.

### I11 — Merge precedence of configuration sources
- **Where:** `app/Main.hs:72-75` (`fromEnvironment <> fromConfigfile <> fromCommandline`), `Configuration.hs:158-177` (scalars: right-biased `b <|> a`; lists/sets/maps: appended; `failureThreshold`: `Semigroup DLSeverity` is "last wins").
- **Upheld today:** the argument order in `main` and the per-field choice of `<|>` vs `<>`.
- **If broken:** command line stops overriding file/environment.
- **Not encoded:** the precedence is a policy, now visible field by field in the record-syntax `<>`; making it a type (e.g. `Last`/`Sum` wrappers per field) would change the public record types.

### I12 — Severity override precedence
- **Where:** `src/Hadolint/Lint.hs:72-76`.
- **Upheld today:** composition order: Style is applied first and Error last, so a rule listed in several override lists ends up with the *most severe* one; `ignoreRules` then removes by code regardless of severity.
- **If broken:** different effective severity for rules present in multiple lists.
- **Not encoded:** it is behaviour, not shape; documented here. Changing the representation of the four lists (e.g. one `Map RuleCode DLSeverity`) would change the public `Configuration` type and the semantics of duplicates.

### I13 — Rule code, module name, registration and cabal listing must stay in sync
- **Where:** each `src/Hadolint/Rule/DLxxxx.hs` (`code = "DLxxxx"` literal, e.g. `DL3061.hs:10`), the list in `Process.hs:121-210` (`failures`), `hadolint.cabal` `exposed-modules`, `Process.hs` imports, README/docs rule table.
- **Upheld today:** by convention and review. `RuleCode` is an `IsString` newtype, so any string is a valid code; the registration list is a hand-written `<>` chain.
- **If broken:** a rule that is never run, a typo'd code that cannot be ignored by its documented name, or two rules sharing a code.
- **Not encoded:** doing so needs either Template Haskell/codegen over ~80 modules or a registry type with every rule carrying its code, a large change to every rule module and to `hadolint.cabal` for modest gain. Tests (`RegressionSpec`, per-rule specs) catch most mismatches.

### I14 — Rule state `Acc | Empty` means "no `FROM` seen yet" and every transition must handle it
- **Where:** `DL3009.hs:11-19,69-84`, `DL3010.hs:11-17,100-140`, `DL3022.hs:9-12,36-52`, `DL3042.hs:21-24,70-113`, `DL3045.hs:20-23,48-76`, `DL3057.hs:21-24,66-77`, `DL3033/3041`, `DL3059.hs:8-11`, `Shellcheck.hs:20-30,95-190`.
- **Upheld today:** each rule hand-writes both an `Empty` clause and an `Acc` clause per transition; in the `Acc` clause the compiler only checks totality, not that the two clauses agree (e.g. `Shellcheck.hs` has three near-identical `Empty`/`Acc` pairs with different defaults, `DL3009.emptyImage` fakes a base image).
- **If broken:** wrong results for Dockerfiles that begin with `ARG`/`ENV`/`SHELL`/`ONBUILD` before `FROM` or for rules evaluated under `ONBUILD`.
- **Not encoded:** each rule's `Empty` has rule-specific meaning (including pre-`FROM` and `ONBUILD` contexts) and the 15+ rules would each need re-modelling with a high regression risk for little gain; a shared abstraction would be harder to read than the current explicit clauses.

### I15 — `Stage`/`None` and `rememberStage` are duplicated between DL3042 and DL3045 (and similar in DL3033/DL3041)
- **Where:** `DL3042.hs:16-25,82-113`, `DL3045.hs:14-23,48-76`.
- **Upheld today:** copy/paste; they must stay equivalent (stage inheritance through `FROM <alias>`).
- **If broken:** the two rules disagree about which stage inherits which flag.
- **Not encoded:** the two copies differ in their payload (`noCacheMap` vs `workdirSet`) and `Stage` would need to move into `Hadolint.Rule`, clashing with `stage`/`Stage` names in other rule modules.

### I16 — Rules that care about `ONBUILD` must be registered as `r <> onbuild r`; `onbuild` assumes the wrapped instruction is not itself `ONBUILD`
- **Where:** `Rule.hs:262-270`, `DL3009.hs:22-24`, `DL3042.hs:27-29`, `Shellcheck.hs:32-34`, others.
- **Upheld today:** convention per rule; Docker rejects `ONBUILD ONBUILD`, the parser is trusted to as well.
- **If broken:** instructions inside `ONBUILD` are skipped by a rule, or double-unwrapped.
- **Not encoded:** whether a rule applies to ONBUILD is a per-rule decision; a type-level flag would not know which is right.

### I17 — Failure output order: rule registration order + `unstableSort` on line only
- **Where:** `Rule.hs:94-96` (`Ord CheckFailure` compares `line` only while `Eq` compares all fields), `Formatter/Format.hs:101` (`Seq.unstableSort`), `Process.hs:121-210` (order of `<>`).
- **Upheld today:** the output order for failures on the same line is a function of the current sort implementation and the order rules are chained; golden tests depend on it.
- **If broken:** reordered output (users diffing results), and `compare a b == EQ` while `a /= b`.
- **Not encoded:** changing `Ord`/sorting changes output order, which the task forbids.

### I18 — Pragma line arithmetic: `ignore` pragma at line *n* applies to line *n+1*; stage pragmas are keyed by the first line of a stage
- **Where:** `Pragma.hs:22-50`, `Process.hs:102-122`.
- **Upheld today:** `Map.insert (line + 1)` in `Pragma` and `SMap.lookup line` / `x < line` in `Process` must agree; every `FROM` inserts an empty entry so "last key < line" is the current stage.
- **If broken:** pragmas apply to the wrong line/stage (see S1).
- **Not encoded:** the line-offset convention is spread over two modules but small; the `lookupLT` change in I2 removed the `0` sentinel key trick. A newtype for "pragma target line" would add noise for two use sites.

### I19 — `ruleList` is non-empty, so `Just ignores@(_ : _)` in `Pragma` is always true
- **Where:** `Pragma.hs:27,36,49` and `:77` (`sepBy1`).
- **Upheld today:** `sepBy1` plus a redundant list pattern.
- **If broken:** an empty ignore list would be silently ignored rather than rejected.
- **Not encoded:** `parseIgnorePragma :: Text -> Maybe [Text]` is exported and used by `PragmaSpec`; changing its type would require changing test expectations, and `Control.Monad.Combinators.NonEmpty` is not a declared dependency.

### I20 — `Format.errorMessage*`/`errorPosition` take `NE.head` of the error bundle
- **Where:** `Formatter/Format.hs:123,127,134`, `Formatter/Gnu.hs:48`.
- **Upheld today:** `ParseErrorBundle` already stores a `NonEmpty`; this is checked by megaparsec's types. Nothing to do.
- **Already encoded** by `ParseErrorBundle` holding a `NonEmpty`. No change.

### I21 — Output path/format lists are paired by `zipWithDef`, whose termination clauses must precede the recursive ones
- **Where:** `Formatter.hs:52-60`.
- **Upheld today:** clause order: `[] [f]` and `[p] []` must come before `[] (f:fs)` / `(p:ps) []`, otherwise an extra default pair is emitted at the end.
- **If broken:** an additional spurious output (to stdout) is produced.
- **Not encoded:** a rewrite would risk subtly changing which outputs are written; the function is small and exercised by tests.

### I22 — `Shell.ParsedShell`'s three fields describe the same script
- **Where:** `Shell.hs:51-55,139-140`, pattern matched positionally in `Shell.hs:87,178` and `DL4006.hs:44`.
- **Upheld today:** only `parseShell` should build one; the constructor is exported.
- **If broken:** `original`, `parsed` and `presentCommands` disagree and different rules see different scripts.
- **Not encoded:** hiding the `ParsedShell` constructor (smart constructor) would break test code and rule modules that pattern match on it.

### I23 — `Shellcheck.newStage`: a non-empty `Map.filter (== imageName) stages` is checked before `getIdx`, so `getIdx []` is unreachable; `stageOpts` always contains `stageIdx`
- **Where:** `Rule/Shellcheck.hs:77-92,126-128`.
- **Upheld today:** `if Map.null (...)` branch; `getIdx [] = 0` is a dead fallback. `Map.update` on `stageIdx` silently does nothing if the key were missing.
- **If broken:** wrong shell options attached to a stage.
- **Encoded:** `Shellcheck.newStage` now does `case Map.lookupMin (Map.filter ...)` with a single `inherit` helper; the unreachable `getIdx []` and the pre-check/`getIdx` split are gone. (`stageOpts` always containing `stageIdx` is **not encoded**.)

### I24 — Rules with `DLIgnoreC` default severity are "off by default"
- **Where:** `DL3057.hs:20`, other rules with `severity = DLIgnoreC`; filter in `Lint.hs:87`.
- **Upheld today:** only through `fixSeverity`; a rule's own `severity` is overwritten when the user lists its code.
- **If broken:** an off-by-default rule would appear in output.
- **Not encoded:** it is the interplay of one rule field and one filter; see I9.

### I25 — A rule's `step` only adds failures through `addFail`, and "done"-style rules (`veryCustomRule`) must produce all failures in the callback
- **Where:** `Rule.hs:205-221`, `DL3010.hs:19-40` (`check _ _ (From _) = emptyState Empty` discards the failures accumulated so far), `DL3057.hs`.
- **Upheld today:** by those rules never adding failures from `check`.
- **If broken:** failures lost on `FROM`.
- **Not encoded:** the `Rule`/`State` API would need a split between step-failures and final-failures; every rule would change.

## Suspected bugs

Not fixed, per the task rules.

### S1 — `# hadolint stage ignore=...` does not apply to failures on the stage's own `FROM` line
`Process.hs:116-120` only looks at keys `< line`, but the key of a stage is the `FROM` line itself.
```
# hadolint stage ignore=DL3006
FROM ubuntu
RUN true
```
`hadolint` still reports `2 DL3006` (exit 1). The pragma is only effective on later lines of the stage.

### S2 — `COPY --from=<n>` referencing the *current* stage by index/alias-less number is accepted by DL3022
`DL3022.hs:24-31`: `count` already includes the current `FROM`, so `v < nameCount` also accepts the current stage's own index.
```
FROM alpine
COPY --from=0 a b
```
No DL3022/DL3023 is reported (only DL3006/DL3045); DL3023 handles the alias case only.

### S3 — `DL3021` tests emptiness of `t` but takes `Text.last` of `dropQuotes t`
`DL3021.hs:22`. For a destination of only quotes, `dropQuotes` yields empty text and `Text.last` raises. Verified: `printf 'FROM a:1\nCOPY x y ""\n' | hadolint -` aborts with `Data.Text.last: empty input` (exit 1, no lint output).

### S4 — `Monoid DLSeverity` violates the monoid laws
`Rule.hs:59-61`: `_ <> s2 = s2` with `mempty = DLIgnoreC`, so `x <> mempty = DLIgnoreC /= x`. `Semigroup OutputFormat`/`mempty = TTY` (`Format.hs:~45`) has the same shape. Harmless today because `failureThreshold`/`formats` are only combined through the `Maybe`/list wrappers, but a future `mconcat` would misbehave.

### S5 — `Ord CheckFailure` is inconsistent with `Eq` and combined with `Seq.unstableSort`
`Rule.hs:94-96`, `Format.hs:101`. Failures on the same line have no specified relative order.

### S6 — `severityText` returns `""` for `DLIgnoreC`
`Format.hs:105-110`. Unreachable today (filtered by `fixSeverity`) but a `-f json` consumer calling the library function directly would get an empty level.
