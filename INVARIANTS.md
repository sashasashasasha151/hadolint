# Type-enforceable invariants in hadolint

Line numbers refer to the code after step 2 (the tree as it is now).

## I1 — Ignore pragmas always carry at least one rule code
- **Invariant**: a parsed `# hadolint ignore=...` (also `stage`/`global`) pragma has a non-empty list of rule codes.
- **Where**: `src/Hadolint/Pragma.hs` `ruleList` (~85), `ignored`/`stageIgnored`/`globalIgnored` (~19-47), `parseIgnorePragma` & co. (~49-57).
- **Upheld today**: the parser used `sepBy1`; each consumer re-checked with a `Just ignores@(_ : _)` pattern to discard a case that cannot happen.
- **If broken**: a parser changed to `sepBy` would compile, yielding `Just []`; the consumers' guard silently drops it, and a stage pragma would be skipped instead of reset.
- **Encoded**: the parsers now return `Maybe (NonEmpty Text)` and `ruleList` builds a `NonEmpty` (`(:|) <$> ruleName <*> many ...`, same grammar as `sepBy1`). The redundant `(_ : _)` guards are gone. Returning `Just []` from a parser is now a type error.

## I2 — A shell word id identifies a word, and is not an arbitrary `Int`
- **Invariant**: `CmdPart.partId` is a ShellCheck token id; ids are only compared with each other (ordering = position), and `maxBound` means "no value follows" in `getValueId`.
- **Where**: `src/Hadolint/Shell.hs` `PartId`/`CmdPart` (~40-47), `extractAllArgs` (~215), `getAllFlags`, `getArgsNoFlags`, `dropFlagArg`, `getFlagArg`, `getValueId` (~315).
- **Upheld today**: by convention; the ids are bare `Int`.
- **If broken**: `CmdPart "x" (length args)` or comparing `partId` with a line number / count (`countFlag f cmd > partId p`) type-checked.
- **Encoded**: `newtype PartId = PartId Int` (Eq, Ord, Show); `CmdPart.partId :: PartId`, `getValueId :: PartId -> [CmdPart] -> PartId`. `partId p > countFlag f cmd` or `CmdPart "x" 3` is now a compile error. (`ShellSpec` now writes `PartId 2`.)

## I3 — Lint is only run on at least one Dockerfile
- **Invariant**: the list of files handed to `lintIO` is non-empty.
- **Where**: `app/Main.hs` `execute`/`runLint` (~45-60), `src/Hadolint/Lint.hs:30` (already `NonEmpty`).
- **Upheld today**: `runLint` did `NonEmpty.fromList (dockerfiles cmd)`, which is only safe because `execute` happens to match the `dockerfiles = []` case first.
- **If broken**: reordering/removing the `execute` clause, or calling `runLint cmd conf` from a new place, crashes with `fromList: empty list`.
- **Encoded**: `runLint` now takes the `NonEmpty FilePath`; `execute` obtains it with `NonEmpty.nonEmpty`, the only way to call `runLint`. Calling it without proof of non-emptiness is a compile error. Behaviour (message, exit code, `--version` precedence) is unchanged.

## I4 — `DLIgnoreC` is not a real severity for a reported failure
- **Invariant**: failures reaching formatters/exit-code logic never have severity `DLIgnoreC`; it is a "drop this" sentinel (and is the `Monoid` unit).
- **Where**: `src/Hadolint/Rule.hs:20-25`, `Lint.hs:87` (filter), `Formatter/Format.hs:103` (`severityText _ = ""`), `Formatter/Codeclimate.hs:104`, `Rule/DL1001.hs:13`, `Rule/DL3057.hs:25` (rules whose default is ignore), `app/Main.hs` `noFailure`.
- **Upheld today**: `fixSeverity` filters them out in `Lint.analyze`.
- **If broken**: `Format.Result "f" mempty (Seq.singleton CheckFailure{severity = DLIgnoreC,..})` compiles and prints with an empty severity string.
- **Not encoded**: separating "configurable severity" from "reported severity" would split `DLSeverity` and `CheckFailure`, which every rule (~70 files), the formatters, the YAML/CLI/env parsers and tests construct; the failure-threshold also legitimately accepts `ignore`. The cost in readability outweighs the benefit.

## I5 — Constructor order of `DLSeverity` is the severity order
- **Invariant**: `Error < Warning < Info < Style < Ignore` through derived `Ord`; `noFailure` uses `severity <= cutoff`.
- **Where**: `Rule.hs:20-27`, `app/Main.hs:25-27`.
- **If broken**: moving `DLStyleC` above `DLInfoC` compiles and silently changes exit codes.
- **Not encoded**: a derived `Ord` with a comment is the idiomatic encoding; a hand-written `Ord` by rank is no safer. Tests cover threshold behaviour.

## I6 — Rule codes look like `DLnnnn`/`SCnnnn`
- **Invariant**: `RuleCode` holds an identifier of rule codes (`DL`/`SC` + digits).
- **Where**: `Rule.hs:74-82` (`IsString`, constructor exported), `Pragma.hs` `ruleName` (~90, only parser that checks characters), `Config/Configuration.hs` (`coerce (ignored :: [Text])`), `Config/Environment.hs:getRulecodes`.
- **Upheld today**: only the pragma parser restricts characters; config, env and CLI accept any text (and `RuleCode "dl3000"` never matches anything).
- **If broken**: `ignored: [dl3000]` in YAML, or `"DL 3000" :: RuleCode`, compiles/is accepted and silently ignores nothing.
- **Not encoded**: hadolint accepts arbitrary codes today (users ignore third-party/unknown codes, `SC` codes are ShellCheck's), so a validating smart constructor would have to reject input that is accepted today or be a no-op.

## I7 — Rules' accumulator "Empty" means "no FROM seen yet"
- **Invariant**: each rule's `Acc` has an `Empty` constructor for "before first `FROM`", and its transitions handle `Empty` consistently (e.g. DL3009, DL3022, DL3045, DL3049, DL3057, DL3059, DL3010).
- **Where**: `Rule/DL3009.hs:10-17`, `DL3045.hs:22`, `DL3049.hs:20`, `DL3057.hs:16`, `DL3010.hs:11`, …
- **Upheld today**: each helper pattern-matches `Empty` (some map `Empty -> Empty`, so e.g. `markGood Empty = Empty` loses the update).
- **If broken**: a new helper that forgets `Empty` compiles under `-Wno-incomplete`, or silently returns `Empty`.
- **Not encoded**: rewriting every accumulator as `Maybe`/GADT-indexed state changes ~12 rules with differing semantics; no safety gain beyond the existing sum types.

## I8 — Stage names, aliases and image names are all `Text`
- **Invariant**: `StageID.src`/`name` (DL3057), `Acc.names`/`stages` maps (DL3022, DL3004, DL4006, DL3009, DL3045) key on a stage *name* (alias, or image name when no alias), never on a tag or label.
- **Where**: `Rule/DL3057.hs:11-14`, `DL3022.hs:11`, `DL4006.hs:15-19`, `DL3045.hs:14-19`.
- **If broken**: `StageID (imageName image) tag line` (swapped/wrong text) compiles.
- **Not encoded**: the names are produced by `language-docker` (`ImageAlias`, `imageName :: Text`); the mix of alias and image-name keys is intentional (a stage can be referred to by either), so a single newtype would need conversions everywhere for little checking.

## I9 — Label schema keys are label names
- **Invariant**: `LabelSchema` maps label *names* to a type; `LabelName` is `type LabelName = Text`.
- **Where**: `Rule.hs:109,151`, `Config/Environment.hs:103-117` (`coerce tln :: Text`), `Config/Commandline.hs:278-287`, `Rule/DL3049..DL3058`.
- **If broken**: `Map.fromList [(labelValue, Email)]`, or a pair from `Label` swapped, compiles.
- **Not encoded**: values come out of `language-docker`'s `Label` as `Text`; a newtype would need wrapping at each use with no new checks (the schema is user data, never validated).

## I10 — `Command.flags` is derived from `Command.arguments`
- **Invariant**: every `CmdPart` in `flags` has the same `partId` as an element of `arguments`; `name`/`arguments`/`flags` are built together by `parseShell`.
- **Where**: `Shell.hs:49-53`, `parseShell` (~150), `dropFlagArg`, `getArgsNoFlags`, `getFlagArg`.
- **If broken**: `Command "rm" [] [CmdPart "r" (PartId 7)]` compiles; `getArgsNoFlags`/`getFlagArg` then behave inconsistently.
- **Not encoded**: tests (and rules) construct/pattern-match `Command` directly; making it abstract with a smart constructor would force rewriting them (`Command n args _` patterns in ~10 rules).

## I11 — The output of `Result` is either a parse error or a list of checks
- **Invariant**: `Result.errors` and `Result.checks` are never both non-empty; `errors` has at most one element.
- **Where**: `Formatter/Format.hs:91-101` (`toResult` is the only producer), all formatters, `app/Main.hs:25-28`.
- **If broken**: `Result "f" (Seq.fromList [e1,e2]) failures` compiles; formatters print both.
- **Not encoded**: the `Result` constructor and its three-field shape is used by all 9 formatters and by tests (`Result "<string>" mempty ...`), which may not change expectations; an `Either` encoding would change them all.

## I12 — Formats and output paths are paired positionally
- **Invariant**: `--format`/`--output` lists are zipped; a single missing side defaults to `-`/`tty`.
- **Where**: `Formatter.hs:57-68`, `Config/Configuration.hs` (`formats`), `Config/Commandline.hs` (`output`).
- **If broken**: `write ["a","b"] [TTY] …` compiles and the pairing rule (first path pairs with first format) is implicit.
- **Not encoded**: the lists come from independent option sources (env/file/CLI) merged by `<>` and must keep today's lenient pairing; a pairs-type would change how they combine.

## I13 — A `Rule`'s failures are ordered by line only, but compared fully
- **Where**: `Rule.hs:95-96` (`Ord CheckFailure` compares `line` only, `Eq` is derived).
- **If broken**: `Set CheckFailure` would merge distinct failures on one line, as `compare a b == EQ` while `a /= b`; `Seq.unstableSort` in `toResult` thus has no defined order for failures on the same line.
- **Not encoded**: out of scope for a new type (instance consistency); see Suspected bugs.

## Suspected bugs (not fixed)

- **`Ord`/`Eq` mismatch and unstable output order** (`Rule.hs:95`, `Formatter/Format.hs:`toResult`): failures on the same line are ordered by `Seq.unstableSort` on a line-only comparison; order among them is therefore unspecified. (Not reproduced; derived from reading the code. All findings in this section are from code reading, not from running inputs.)
- **`markGood Empty = Empty`, `markSilentByAlias _ Empty = Empty`** (`DL3049.hs`): `COPY --from`/`LABEL` before the first `FROM` are discarded rather than remembered.
- **`Environment.getFailureThreshold`** (`Environment.hs:~117`): an invalid `HADOLINT_FAILURE_THRESHOLD` is silently ignored, while an invalid `failure-threshold` in the config file is a parse error.
- **`convertToLabelSchema`** (`Environment.hs:~108`): `HADOLINT_REQUIRE_LABELS="foo"` (no colon) yields type text `""`, which `readEitherLabelType` maps to `RawText`, so a label with a missing type is accepted silently.
