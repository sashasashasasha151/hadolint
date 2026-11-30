# Invariants that types could enforce

Line numbers refer to the code *before* step 2 where an entry is "Not encoded",
and to the new code where "Encoded".

## I1 — At least one Dockerfile when linting
- **Invariant:** `lintIO` and the lint driver only run with a non-empty list of files.
- **Where:** `app/Main.hs` (`execute`, `runLint`), `src/Hadolint/Lint.hs` (`lintIO`).
- **Upheld today:** `execute` rejects `dockerfiles = []` before `runLint` calls `NonEmpty.fromList`.
- **Breaks:** a new caller of `runLint cmd conf` with `dockerfiles cmd == []` type-checks and crashes in `NonEmpty.fromList`.
- **Encoded:** `runLint` now takes a `NonEmpty FilePath`; `execute` builds it with `NonEmpty.nonEmpty` and handles the empty case in one place. `runLint cmd [] conf` is a type error.
  `CommandlineConfig.dockerfiles` stays `[String]` (an empty list is valid parse output, and the message/exit code are unchanged).

## I2 — One result per input file
- **Invariant:** `lintIO` returns exactly as many results as files, so `NonEmpty` output is justified.
- **Where:** `src/Hadolint/Lint.hs` `lintIO`/`lint`.
- **Upheld today:** `lint` is list-in/list-out; `lintIO` re-wraps with `NonEmpty.fromList`.
- **Breaks:** changing `lint` to drop or filter files still compiles, and `fromList []` crashes.
- **Encoded:** new `lintNonEmpty :: NonEmpty (Text, Either …) -> NonEmpty Result` (shared `lintTraversable`, `parTraversable`), used by `lintIO`; no `fromList`. A body that filters the input no longer type-checks. `lint` is kept for API/tests.

## I3 — Ignore pragmas carry at least one rule code
- **Invariant:** a parsed `# hadolint ignore=…` / `stage` / `global` pragma has ≥1 code.
- **Where:** `src/Hadolint/Pragma.hs` (`ruleList` uses `sepBy1`; `ignored`, `stageIgnored`, `globalIgnored` re-check with `Just ignores@(_ : _)`).
- **Upheld today:** parser shape plus a redundant runtime `(_ : _)` match.
- **Breaks:** a parser returning `Just []` compiles; consumers need the defensive pattern.
- **Encoded:** `parseIgnorePragma`, `parseStageIgnorePragma`, `parseGlobalIgnorePragma` and the internal parsers return `NonEmpty Text`; `ruleList` is built as `(:|) <$> ruleName <*> many …` (same grammar as `sepBy1`). The defensive match is gone; returning `Just []` is a type error.

## I4 — "No value argument" is not a number
- **Invariant:** a flag may have no following value argument.
- **Where:** `src/Hadolint/Shell.hs` `getValueId`, `dropFlagArg`, `getFlagArg`.
- **Upheld today:** sentinel `maxBound :: Int` meaning "none", relying on no real part id being `maxBound`.
- **Breaks:** `getValueId` result used as a real id (e.g. compared/looked up) silently matches nothing or the wrong thing.
- **Encoded:** `getValueId :: Int -> [CmdPart] -> Maybe Int`; callers must handle `Nothing` (they drop it).

## I5 — `ParsedShell` is consistent
- **Invariant:** `presentCommands` is derived from `parsed`, which is derived from `original`.
- **Where:** `src/Hadolint/Shell.hs` (`ParsedShell`, `parseShell`), `Rule/DL4006.hs:38`.
- **Upheld today:** only `parseShell` is meant to build it, but the constructor was exported.
- **Breaks:** `ParsedShell "rm -rf /" parseResultOfOtherText []` compiles.
- **Encoded:** `Hadolint.Shell` now has an explicit export list; the `ParsedShell` constructor is hidden (fields `original`, `parsed`, `presentCommands` still exported as readers). `Shell.ParsedShell a b c` outside the module is a compile error; DL4006 uses `Shell.original`.

## I6 — `Command.flags` are a subset of `Command.arguments` (by `partId`)
- **Where:** `Shell.hs` `Command`, `parseShell`, `getArgsNoFlags`, `dropFlagArg`, `getFlagArg`.
- **Upheld today:** only `parseShell` builds commands via `getAllFlags`; helpers like `getArgsNoFlags` rely on flag ids matching argument ids; `dropFlagArg` builds a new `Command` reusing `flags`.
- **Breaks:** `Command "x" [] [CmdPart "f" 1]` compiles.
- **Not encoded:** tests (`ShellSpec`) and rules build `Command`/`CmdPart` literals directly, and a correct encoding (flags as ids into arguments) would rewrite every rule that pattern-matches `Command n args flags`. Cost outweighs benefit.

## I7 — A `Result` is either a parse error or a list of checks
- **Invariant:** `errors` has exactly one element and `checks` is empty, or `errors` is empty.
- **Where:** `src/Hadolint/Formatter/Format.hs:91-101` (`Result`, `toResult`) and all formatters pattern-matching `Result filename errors checks`.
- **Upheld today:** `toResult` is the only builder by convention; constructor exported.
- **Breaks:** `Result "f" (Seq.fromList [e1,e2]) failures` compiles and formatters print both.
- **Not encoded:** a sum type would require rewriting 9 formatters and their exported `Result (..)` API (used by `Helpers.hs`); each formatter's output ordering (errors then checks) would have to be re-derived. Judged too invasive for the benefit.

## I8 — Severity order and the meaning of `DLIgnoreC`
- **Invariant:** derived `Ord DLSeverity` order is Error < Warning < Info < Style < Ignore and is relied on by `noFailure` (`<= cutoff`); `DLIgnoreC` is never a reportable severity (filtered in `fixSeverity`, rendered `""` by `severityText`, not valid output).
- **Where:** `Rule.hs:17-24`, `Lint.hs` `fixSeverity`, `Formatter/Format.hs` `severityText`, `app/Main.hs` `noFailure`.
- **Upheld today:** constructor order in the declaration and one filter.
- **Breaks:** reordering constructors changes exit codes; `CheckFailure {severity = DLIgnoreC}` can reach a formatter if `fixSeverity` is bypassed (e.g. `Process.run`).
- **Not encoded:** the failure threshold, config overrides and rules all legitimately use `DLIgnoreC` (`"none"`/`"ignore"`); splitting into reportable/non-reportable types would touch every rule (`severity = …`) and the public API.

## I9 — Rule codes are well-formed
- **Invariant:** `RuleCode` values look like `DLnnnn`/`SCnnnn`.
- **Where:** `Rule.hs` `RuleCode`, `IsString` instance; `Config/Environment.hs` `getRulecodes`; `Configuration.hs` YAML parsing via `coerce`.
- **Upheld today:** by convention in rule files; pragma parser restricts characters to `DLSC0-9`.
- **Breaks:** `"dl 3000" :: RuleCode`.
- **Not encoded:** configuration files and env vars intentionally accept arbitrary text today (unknown codes are just ignored); a validating constructor would have to reject or keep those inputs, giving no safety for the main source of values.

## I10 — Positional / boolean configuration
- **Invariant:** `Configuration`/`PartialConfiguration` have 5 `Bool` fields (`noFail`, `noColor`, `verbose`, `strictLabels`, `disableIgnorePragma`) constructed positionally in `Configuration.hs` (`def`, `applyPartialConfiguration`), `Environment.hs`, `Commandline.hs`; and `PartialConfiguration`'s `Semigroup` combines fields positionally.
- **Breaks:** swapping two positional `Bool`s compiles.
- **Not encoded:** newtype per flag touches the public record, YAML/CLI/env parsers and tests (`Helpers.hs`, config specs); only reordering adjacent equal-typed fields is at risk and is covered by the config tests.

## I11 — Pragma/stage maps are keyed by line, with 0 as "before first stage"
- **Where:** `Pragma.hs` (`IntMap`), `Process.hs` `stageIgnores` (`0 : …`, `last ls`).
- **Upheld today:** the list always starts with 0 so `last` is safe; keys are `line + 1` of the pragma comment.
- **Breaks:** a key of 0 or a `Linenumber` vs `Int` mix-up compiles (`ignores :: Int -> …`).
- **Not encoded:** a non-empty/`Map.lookupLE` encoding is a partial-function removal (out of scope); a `Linenumber` newtype is owned by `language-docker`.

## I12 — Stage bookkeeping in rule accumulators
- **Where:** `Rule/Shellcheck.hs` (`stageIdx` must be a key of `stageOpts`; `Empty` vs `Acc`), `DL3022.hs` (`Empty` ≡ `Acc 0 ∅`), `DL3009.hs` (`emptyImage` "scratch" pretends a FROM exists; `dockerClean` Bool), `DL3045.hs`, `DL3057.hs`/`DL3049.hs` (`StageID` names as bare `Text`; "current stage ∈ one of the sets").
- **Breaks:** an accumulator whose `stageIdx` is not in `stageOpts` compiles; the `Map.update` calls silently do nothing.
- **Not encoded:** each is local to one rule file and the rules' states are intentionally private; encoding would need per-rule index types that make rules harder to read than the current mutual `Empty`/`Acc` cases.

## I13 — Label names / types
- **Where:** `Rule.hs` `type LabelName = Text`, `LabelSchema`; `Environment.hs` `convertToLabelSchema` (`coerce`).
- **Breaks:** any `Text` (including a label *value*) can be used as a `LabelName`; empty label names are accepted.
- **Not encoded:** `LabelName` is a public type alias re-exported from `Hadolint` and compared against `language-docker` `Text` labels; a newtype would require wrapping at every label rule (DL3049–DL3058) with no new guarantee since any name is valid.

# Suspected bugs (not fixed)

1. **`CheckFailure` has `Eq` over all fields but `Ord` over `line` only** (`Rule.hs`, `instance Ord CheckFailure`). `Rule/Shellcheck.hs` (`runShellCheck`) builds `Set.fromList [toFailure line c | …]`; all failures from one `RUN` share a line, so the `Set` keeps only one ShellCheck finding per instruction. Example:

   ```
   FROM debian:1
   RUN echo $a $b; cd /x; ls $(pwd)
   ```
   reports only SC2046, while the same commands on separate `RUN` lines report SC2086, SC2164 and SC2046 each.
