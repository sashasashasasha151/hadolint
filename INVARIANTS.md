# Invariants in hadolint

Paths are relative to the repository root. Line numbers refer to the code
*before* the step-2 changes. Each entry ends with `Encoded:` or `Not encoded:`.

## Invariants

### I1 — Severity names: parser, printer and second parser must agree
`readEitherSeverity`, `readMaybeSeverity` and `Pretty DLSeverity` each spell out
the same name↔constructor table by hand (`"none"` is an extra alias for
`DLIgnoreC`).
- Where: `src/Hadolint/Rule.hs:40-72`; also `Formatter/Format.hs:105-110`
  (`severityText`, a third table that maps `DLIgnoreC` to `""`).
- Upheld today: copy/paste discipline.
- If broken: `--failure-threshold`, config-file and env-var parsing accept
  different words, or `--verbose` prints a name that cannot be read back.
- Encoded: `Rule.hs`: new total `severityName :: DLSeverity -> Text` is the only name table; `readMaybeSeverity` looks the name up by enumerating the (new) `Bounded`/`Enum` instance, `readEitherSeverity` is defined on top of it, `Pretty` uses `severityName`. The `none` alias is the only extra case. `Format.severityText` is left as is: it intentionally differs (`""` for ignore) and is a display function, not part of the round trip.

### I2 — Output-format names: parser and printer must agree
`readMaybeOutputFormat` and `Pretty OutputFormat` are two hand-written tables.
- Where: `src/Hadolint/Formatter/Format.hs:47-85`.
- Upheld today: copy/paste discipline. A new constructor without a `read` case
  compiles (the reader has a wildcard).
- If broken: a format that can be printed but not requested, or vice versa.
- Encoded: `Format.hs`: total `outputFormatName`, `Bounded`/`Enum` derived, `readMaybeOutputFormat` is the inverse by enumeration, `Pretty` uses the name. A new constructor now needs exactly one new clause and gets parsing for free.

### I3 — Label-type names: parser and printer must agree
`readEitherLabelType` and `Pretty LabelType` are two hand-written tables
(`""` is an extra alias for `RawText`).
- Where: `src/Hadolint/Rule.hs:108-136`.
- Upheld today: copy/paste discipline.
- If broken: as I2, for `--require-label`, config file and env var.
- Encoded: `Rule.hs`: total `labelTypeName`, `Bounded`/`Enum`, `readEitherLabelType` by enumeration (plus the `""` alias), `Pretty` uses the name.

### I4 — `Configuration` and `PartialConfiguration` fields must line up positionally
`PartialConfiguration` mirrors `Configuration` field by field, in the same
order. `applyPartialConfiguration`, `Default Configuration`, the `Semigroup` and
`Monoid` instances of `PartialConfiguration` all use 14-ary positional
constructor application. `Commandline.parseConfiguration` and
`Environment.getConfigFromEnvironment` also build `PartialConfiguration`
positionally, and five consecutive fields have the same type `[RuleCode]`.
- Where: `src/Hadolint/Config/Configuration.hs:21-37,40-72,118-167`;
  `Config/Commandline.hs:86-101`; `Config/Environment.hs:20-35`.
- Upheld today: order of arguments, nothing else. Swapping two `[RuleCode]`
  arguments type-checks.
- If broken: e.g. `--warning` silently becomes `--error`; merging of
  environment/config file/command line picks the wrong combinator for a field.
- Encoded: partly. `Configuration.hs`: `Default Configuration`, `applyPartialConfiguration` and the `Semigroup`/`Monoid PartialConfiguration` instances now use record syntax, so swapped same-typed fields or a forgotten field no longer type-check silently (missing fields warn under `-Wall`). **Not encoded:** the applicative construction in `Commandline.parseConfiguration` and `Environment.getConfigFromEnvironment` stays positional; making it name-based needs `ApplicativeDo`/newtype wrappers per list for little gain, and the parsers' order also drives `--help` output. Wrapping each `[RuleCode]` in a distinct newtype would be the next step.

### I5 — Merge strategy per field: list-like fields concatenate, scalar fields are last-wins
In the `Semigroup PartialConfiguration` the list/set/map fields use `<>` (and
the `Semigroup DLSeverity`/`OutputFormat` instances are "last wins") whereas
`Maybe Bool` fields use `b <|> a`. Priority is env < config file < command line
(`app/Main.hs:75-78`), and `applyPartialConfiguration` repeats the same
choice a second time against `def`.
- Where: `Configuration.hs:118-167`, `Main.hs:72-80`, `Rule.hs:62`, `Format.hs:68`.
- Upheld today: convention; positional (see I4).
- If broken: a command-line `--no-fail` stops overriding a config file, etc.
- Encoded: partly, by the same record-syntax rewrite: each field's combinator (`<>` vs `<|>`) is now written next to the field name in one place (`Semigroup PartialConfiguration`), with a comment. Not encoded in types: the choice itself is a policy; the second merge in `applyPartialConfiguration` and the env<file<cmdline order in `Main.main` remain conventions.

### I6 — At least one Dockerfile when linting
`lintIO` takes a `NonEmpty FilePath`, but `Main.runLint` builds it with
`NonEmpty.fromList $ dockerfiles cmd` and relies on `execute` having rejected
`[]` in an earlier clause. `lintIO` then rebuilds a `NonEmpty` from the list
returned by `lint` with `NonEmpty.fromList`, relying on `lint` returning one
result per input.
- Where: `app/Main.hs:48-49,58-63`; `src/Hadolint/Lint.hs:34,40-52`.
- Upheld today: order of `execute` clauses; `lint` being length-preserving.
- If broken: `fromList: empty list` exception.
- Encoded: `Main.execute` now does `NonEmpty.nonEmpty (dockerfiles cmd)` and passes the `NonEmpty` to `runLint`; no `fromList` remains. `Lint.lint` is generalised to `Traversable t => Configuration -> t (..) -> t (..)` (using `parTraversable rseq`, same evaluation as `parList rseq`), so `lintIO` maps `NonEmpty` to `NonEmpty` and its `fromList` is gone. Lists still work for existing callers.

### I7 — `last` on a list that is never empty (stage-ignore lookup)
`stageIgnores` does `last ls` with `ls = 0 : [...]`.
- Where: `src/Hadolint/Process.hs:114-119`.
- Upheld today: the list literal starts with `0:`; the reader must see that.
- If broken: `Prelude.last: empty list`.
- Encoded: `Process.stageIgnores` builds `0 :| [...]` and uses `NonEmpty.last`.

### I8 — `shellBasename` uses `last` on the result of `splitOn`
`Text.splitOn` never returns `[]`, so `last` is safe.
- Where: `src/Hadolint/Shell.hs:131-132`.
- Upheld today: library behaviour of `splitOn` (not visible in types).
- If broken: crash in DL4006 for any `SHELL`/`RUN`.
- Encoded: `Shell.shellBasename` is now `Text.takeWhileEnd (/= '/')`, which is identical in result and has no partial function.

### I9 — Pragma rule lists are non-empty
`ruleList` is `sepBy1`, so every successfully parsed pragma has ≥ 1 rule.
`Pragma.ignored/stageIgnored/globalIgnored` re-check this with
`Just ignores@(_ : _)` (dead branch for `[]`), and the three `parse*Pragma`
functions advertise `Maybe [Text]`.
- Where: `src/Hadolint/Pragma.hs:19-50,55-60,89-92`.
- Upheld today: parser combinator choice plus a redundant runtime check.
- If broken: an empty `Set` entry would be stored for a line (harmless today,
  but for `stageIgnored` it would also create a stage boundary).
- Not encoded: Changing `parseIgnorePragma` & co. to `NonEmpty` would change exported functions that `PragmaSpec` calls with `Maybe [Text]` expectations; the redundant `(_ : _)` guard is harmless and kept. Documented here instead.

### I10 — Stage-boundary keys: `stageIgnored` keys are FROM lines or the line after a pragma
`stageIgnored` stores `mempty` at every `FROM` line and the pragma's rules at
`pragmaLine + 1`; `Process.stageIgnores` then looks up the greatest key that is
strictly less than the failing line (with `0` as sentinel for "before any
stage"). This only means "the current stage" if the pragma is immediately
followed by a `FROM`, and the strict `<` means a failure *on* the FROM line
itself is attributed to the previous stage.
- Where: `src/Hadolint/Pragma.hs:33-48`; `src/Hadolint/Process.hs:114-119`.
- Upheld today: convention (see Suspected bugs S3).
- If broken: ignores leak into or out of stages.
- Not encoded: It is a semantic convention of the pragma format (a pragma applies to the stage that starts on the next line); it would need a different data model for stages (and fixing S3 would change behaviour).

### I11 — Ignore pragma applies to `line + 1`
`Pragma.ignored` keys by `commentLine + 1`; `Process.shouldKeep` looks up the
failure's own line. That only works if the comment is on the line directly
above the instruction.
- Where: `src/Hadolint/Pragma.hs:19-25`; `src/Hadolint/Process.hs:99-113`.
- Upheld today: convention.
- Not encoded: Inherent to the pragma syntax; a type cannot say 'the next instruction'.

### I12 — Failures are ordered by line only; ties keep an unspecified (but deterministic) order
`Ord CheckFailure` compares only `line` while `Eq` compares all fields, so the
two are inconsistent. `Format.toResult` and `app/embedded.hs` sort with
`Seq.unstableSort`. The order of failures on the same line is therefore a
function of rule order in `Process.failures` (the `<>` chain), of how
`Foldl` merges them, of `Seq.unstableSort` internals, and — for rules that
emit failures from their *done* callback (DL3009, DL3010, DL3049, DL3057,
DL3060…) — of `Set`/`Map` iteration order.
- Where: `src/Hadolint/Rule.hs:92-93`; `src/Hadolint/Formatter/Format.hs:101`;
  `app/embedded.hs:56`; `src/Hadolint/Process.hs:134-216`.
- Upheld today: nothing enforces it; output order is simply stable.
- If broken: same-line messages reorder, changing output of every formatter.
- Not encoded: Changing `Ord`/`Eq` or the sort would risk changing output order, which the task forbids. Left documented.

### I13 — Every rule module must be registered in `Process.failures` and in the cabal file
A rule exists only if (a) its module is imported and `<>`-ed in
`Process.failures` and (b) listed in `other-modules`/`exposed-modules` of
`hadolint.cabal`. Also, the module name `DLnnnn` must match the `code`
literal inside it, and the test module `DLnnnnSpec`.
- Where: `src/Hadolint/Process.hs:17-95,125-214`; `hadolint.cabal`.
- Upheld today: manual (I checked: currently consistent).
- If broken: a rule silently never runs, or reports a wrong code.
- Not encoded: Would need Template Haskell / code generation (or a test) to enumerate modules; adding a dependency or generator is not justified. I verified by script that every `DLnnnn` module is imported and registered, listed in the cabal file, and that its `code` literal matches its module name.

### I14 — Rules that take configuration need it threaded in by hand
`DL3026 allowedRegistries`, `DL3049..DL3058 labelSchema`, `DL3050 strictLabels`
are the only rules with extra arguments; `Process.failures` has to pass the
right one of the three `Configuration` fields to each.
- Where: `src/Hadolint/Process.hs:126-190`.
- Upheld today: types differ for `Set Registry`/`LabelSchema`/`Bool`, so this
  part *is* checked.
- Not encoded: already enforced by the compiler, by distinct argument types (`Set Registry`, `LabelSchema`, `Bool`); no change.

### I15 — Rule state: "no FROM seen yet" is modelled by a second constructor
Many stateful rules use `data Acc = Acc{..} | Empty` where `Empty` stands for
"before the first `FROM`/relevant instruction", and every helper must handle
both. In some rules `Empty` is semantically identical to a particular `Acc`
(DL3022: `Empty ≡ Acc 0 ∅`), in others a fake base image `scratch` is
fabricated (DL3009 `emptyImage`, DL3060 `scratch`) to bridge the two.
`DL3059`'s `reset` returns `Empty` to mean "previous instruction was not RUN".
- Where: `DL3022.hs:11-15,36-48`; `DL3045.hs:19-28,52-82`; `DL3009.hs:11-19,
  59-72`; `DL3010.hs:11-15,92-123`; `DL3049.hs`…`DL3058.hs`; `DL3057.hs`;
  `DL3059.hs`; `DL3060.hs`; `Shellcheck.hs:19-30,50-165`.
- Upheld today: each helper has two clauses; `-Wincomplete-patterns` catches a
  missing clause, but nothing checks that the two clauses agree.
- If broken: first-stage behaviour diverges from later-stage behaviour.
- Encoded: partly. DL3022: the `Empty` constructor was identical to `Acc 0 Set.empty`; it is removed (`data Acc` is now a single record, initial state `Acc 0 Set.empty`), so one fewer pair of clauses can drift. **Not encoded** elsewhere: in the other rules `Empty` really means 'no FROM seen' and often differs in behaviour (placeholder `scratch` images, `Shellcheck` default opts); replacing it with `Maybe`/NonEmpty stage stacks would touch ~12 rules with risk of behaviour change for modest benefit.

### I16 — Shellcheck rule: `stageOpts` and `stages` stay keyed by `stageIdx`
`Acc.stageOpts` must contain an entry for the current `stageIdx`
(`Map.update` is used, which silently does nothing otherwise) and
`Acc.stages` maps indices to aliases; `newStage` looks up the *first* index
whose alias equals the new image's name (`getIdx`).
- Where: `src/Hadolint/Rule/Shellcheck.hs:19-165`.
- Upheld today: `Empty` and `Acc` constructors both create the index-0 entry.
- If broken: `SHELL`/`ARG`/`ENV` changes are silently lost for a stage.
- Not encoded: Would require restructuring the Shellcheck state into a single per-stage structure; the bookkeeping (`getIdx`, `Map.update`) depends on observable quirks that must be preserved.

### I17 — `ONBUILD` rules: `onbuild r` must be combined with the plain rule by hand
Rules that must also look inside `ONBUILD` are written `rule = r <> onbuild r`
(DL3009, DL3060, DL3062, DL4001, Shellcheck, …). Nothing says which rules need
that; forgetting `onbuild` silently skips ONBUILD bodies. `onbuild` also
assumes that `OnBuild` never nests (DL3043 forbids it) and that the rewritten
instruction keeps the `lineNumber`.
- Where: `src/Hadolint/Rule.hs:268-280` and each rule's `rule`.
- Upheld today: convention.
- Not encoded: Whether a rule wants ONBUILD is a per-rule semantic decision; a type-level marker would add noise to ~60 rules.

### I18 — Severity override precedence
`Lint.fixSeverity` composes `makeSeverity` for error ∘ warning ∘ info ∘ style;
the rightmost is applied first, so if a code appears in several lists
`error` wins, then `warning`, `info`, `style`. The ignore filter then drops any
failure whose *final* severity is `DLIgnoreC`, or whose code is in
`ignoreRules`.
- Where: `src/Hadolint/Lint.hs:63-87`.
- Upheld today: order of function composition.
- If broken: user configuration is interpreted differently.
- Not encoded: Comment-level only; encoding precedence as data (an ordered list of `(DLSeverity, [RuleCode])`) is possible but adds indirection for four lines of code.

### I19 — Failures with `DLIgnoreC` never reach a formatter
`DL1001` and `DL3057` have default severity `DLIgnoreC` (opt-in by override).
`severityText` returns `""` for it, `Codeclimate`/`Sarif`/`TTY` fall back with
wildcard branches. This is only correct because `Lint.fixSeverity` filters
`DLIgnoreC` failures before building a `Result`; `Format.Result` is a public
record that anyone can build.
- Where: `Lint.hs:86-87`; `Formatter/Format.hs:105-111`; `Formatter/Sarif.hs:
  160-163`; `Formatter/Codeclimate.hs:105-111`; `Formatter/TTY.hs:50-56`.
- Upheld today: single filter in `Lint`.
- If broken: empty severity strings in output.
- Not encoded: A separate `NonIgnoreSeverity` type would ripple through `CheckFailure`, all formatters, the public `Hadolint` API and many test files.

### I20 — Formatter dispatch is exhaustive over `OutputFormat`
`Formatter.hWrite` pattern-matches every `OutputFormat` constructor (no
wildcard), so adding a format forces a new formatter. Already compiler-checked.
- Where: `src/Hadolint/Formatter.hs:30-47`.
- Not encoded: already enforced by the compiler, by the compiler (no wildcard in `hWrite`); nothing to change.

### I21 — Output destinations and formats are paired positionally
`write` pairs `-o` paths and `-f` formats via `zipWithDef`; the seven clauses
have to cover every combination of `[]`, `[x]` and `(x:xs)` on both sides and
produce the right default (`"-"`, `TTY`). Completeness is checked only by
`-Wincomplete-patterns`, and the semantics (one path with many formats → only
the first format goes to the file) are by clause order.
- Where: `src/Hadolint/Formatter.hs:50-68`.
- Not encoded: The clauses are exhaustive (checked by `-Wincomplete-patterns`); the pairing semantics are the intended behaviour.

### I22 — Shell: `CmdPart.partId` links flags to their source arguments and values to flags
`Command.flags` are `CmdPart`s that reuse the `partId` of the argument they
were split out of (`getAllFlags`). `getArgsNoFlags` removes arguments by
comparing ids; `getFlagArg`/`dropFlagArg` assume the *value* of a flag is the
argument with the smallest id greater than the flag's id (`getValueId`, with
`maxBound` as the "not found" sentinel). That assumes ShellCheck assigns
increasing ids in source order.
- Where: `src/Hadolint/Shell.hs:236-300`.
- Upheld today: convention; sentinel `maxBound`.
- Not encoded: Fixing this needs a richer `Command` model (flags that own their value) from a different ShellCheck AST interface; changing it risks behaviour changes in many rules.

### I23 — `ParsedShell` fields are derived from each other
`ParsedShell { original, parsed, presentCommands }` — `presentCommands` must be
computed from `parsed`, which must be the parse of `original` prefixed with
`#!/bin/bash\n`. The constructor is exported (and pattern-matched
positionally in DL4006 and `Shell.shellcheck`).
- Where: `src/Hadolint/Shell.hs:40-47,176-195`.
- Upheld today: `parseShell` is the only producer.
- Not encoded: Hiding the constructor would break test code (`ShellSpec`) and the exported module API; `parseShell` stays the sole producer by convention.

### I24 — Shellcheck script text and `ShellOpts`
`shellcheck` builds the script as `#!<shell>\n<exports>\n<text>`; the exports
add lines, so reported positions would be offset, and are therefore discarded in
favour of the Dockerfile line. `Shell.hasUnsupportedShebang` is run on the
*raw* text, not the generated script. Suppressed codes (`2187`, `1090`, `1091`)
must stay in sync with how the script is generated.
- Where: `src/Hadolint/Shell.hs:96-125`; `Rule/Shellcheck.hs:49-60,198-205`.
- Not encoded: Depends on external ShellCheck behaviour and on text layout; documented only.

### I25 — Windows-absolute-path check exists twice, one unsafe
`DL3000.isWindowsAbsolute` and `DL3045.isWindowsAbsolute` implement the same
predicate; DL3045's is total (`uncons`), DL3000's uses `Text.index path 0/1`
which requires length ≥ 2 (see Suspected bugs S1).
- Where: `Rule/DL3000.hs:22-25`; `Rule/DL3045.hs:88-93`.
- Not encoded: Unifying the two functions would remove the crash in S1 (a behaviour change), so DL3000's version is left as is and reported as a suspected bug.

### I26 — `dropQuotes`/quote predicate duplicated
`Rule.dropQuotes` and `DL3045.quotePredicate` encode the same "is quote" set.
- Where: `Rule.hs:182-188`; `DL3045.hs:84-87`.
- Encoded: `DL3045.quotePredicate` removed; DL3045 now uses `Rule.dropQuotes` (same set of characters, same `dropAround`).

### I27 — Shared lists that must stay in sync with other lists
- `Commandline` `completeWith` formats list (`Commandline.hs:140-150`) vs
  `OutputFormat` constructors vs the `--format` help text (`:131-134`).
- `Commandline` `completeWith` severities (`:266-275`) vs
  `readEitherSeverity`.
- `Configfile.formatError` message vs the keys parsed in `Configuration.hs:
  186-215`.
- `Shell.nonPosixShells` is used both by `Shell.shellcheck` (substring match on
  shell name) and `DL4006.isNonPosixShell` (prefix match on original text).
- Upheld today: nothing.
- Encoded: partly. by I1–I3: the format/severity/label name tables now come from one definition. **Not encoded:** the `completeWith` lists and help texts in `Commandline` are free-form strings handed to `optparse-applicative` and one of them is already out of sync (S5); changing it would alter shell-completion output. `nonPosixShells` matching mismatch (infix vs prefix) is behaviour and kept.

### I28 — Configuration validation is silent
Unknown format names in `HADOLINT_FORMAT`, unknown severities in
`HADOLINT_FAILURE_THRESHOLD`, and malformed `HADOLINT_REQUIRE_LABELS` entries
are silently dropped (`flt`, `readMaybeSeverity`, `labelSchemaFromText`),
whereas the command line rejects them. `RuleCode` is an unchecked `Text`
(`coerce`d from any string in several places).
- Where: `Config/Environment.hs:60-119`; `Rule.hs:76-86`;
  `Configuration.hs:205-215`.
- Not encoded: The silent dropping is behaviour; making `RuleCode` a smart-constructor type would change what users can pass.

### I29 — `Rule` = left fold over instructions; all state is local to the fold
A `Rule` is `Fold (InstructionPos args) Failures`; the `Monoid` instance of
`Fold` runs all rules in lock-step in a single pass. `veryCustomRule`'s *done*
callback is the only place for look-ahead, and rules must not depend on other
rules' state (they cannot, by construction). `simpleRule` relies on
`customRule` seeing the same instruction stream. Already structurally
enforced by the `Fold` type.
- Where: `src/Hadolint/Rule.hs:196-244`.
- Not encoded: already enforced by the compiler, structurally by the `Foldl.Fold` type; no change.

### I30 — `DL3010` resets its whole state on `FROM`
`check _ _ (From _) = emptyState Empty` discards the state *including
`extracted`*, but failures for this rule are only emitted from the `done`
callback, so an extraction in an earlier stage is forgotten (see S2).
- Where: `src/Hadolint/Rule/DL3010.hs:27`.
- Not encoded: Behaviour (see S2); the state reset is left untouched.

### I31 — Failure `message` text embeds the rule's configuration; `code` is a free-form string
`CheckFailure.code` is `RuleCode Text`; the literal is repeated in each rule
(`code = "DL3xxx"`), in the website docs and in tests; `DL3049-58` build
`message` from the label name.
- Where: all `src/Hadolint/Rule/*.hs`.
- Not encoded: The codes are free text by design; a GADT/phantom per rule would be heavy. Consistency was verified by script (module name = code literal).

## Suspected bugs

These were found while reading; none has been fixed.
### S1 — `DL3000`: `WORKDIR` with a one-character or empty path crashes hadolint
`isWindowsAbsolute` calls `Text.index path 0` and `Text.index path 1`.
```
FROM a
WORKDIR a
```
`hadolint` aborts with `Data.Text.Internal.Fusion.Common.index: Index too large`
(exit 1, no report). `WORKDIR ""` crashes in the same way (index 0).
Location: `src/Hadolint/Rule/DL3000.hs:24`.

### S2 — `DL3010`: archive extracted in a stage is not reported if another `FROM` follows
```
FROM a:1
COPY foo.tar /x
RUN tar -xf foo.tar
FROM b:1
```
Without the last line DL3010 is reported at line 2; with it, nothing is.
Cause: `check _ _ (From _) = emptyState Empty` throws away `extracted` before
`markFailures` runs. `src/Hadolint/Rule/DL3010.hs:27`.

### S3 — Stage-scoped ignore pragma does not cover the `FROM` line itself
```
# hadolint stage ignore=DL3006
FROM a
```
DL3006 is still reported at line 2 although the pragma is for the stage that
starts at line 2. `Process.stageIgnores` only considers keys `< line`
(`src/Hadolint/Process.hs:117`).
Contrast with `# hadolint ignore=DL3006` which does cover the next line.

### S4 — `--ignore` help text says the config-file list is ignored; it is merged
Help: "If present, the ignore list in the config file is ignored"
(`Commandline.hs:197-200`). Actually `ignoreRules` is concatenated
(`Configuration.hs:62,126-134`):
`hadolint -c cfg.yaml --ignore DL3007 f` with `ignored: [DL3006]` in `cfg.yaml`
still suppresses DL3006.

### S5 — Shell completion for `--format` lacks `gnu`
`completeWith` list omits `gnu` although `gnu` is a valid format and in the
help text (`Commandline.hs:140-150`).

### S6 — `Pretty RuleCode` prints Haskell-quoted text
`pretty rc = pretty (show rc)` and `show` of the underlying `Text` adds double
quotes, so `--verbose` shows `"DL3000"` with quotes (`Rule.hs:84-85`).
This is cosmetic and may be intentional.

### S7 — `ignore`-pragma rule names are restricted to the characters `DLSC0-9`
`ruleName` only accepts `D L S C 0-9`; a pragma such as `ignore=DL3006,SC2086`
works, but any other (e.g. lower-case) code makes the *whole* pragma fail to
parse, silently ignoring the valid names next to it (see `PragmaSpec`
"crazy,DL3002"). Possibly intended.
