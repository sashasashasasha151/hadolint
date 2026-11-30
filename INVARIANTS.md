# Invariants that types could enforce

Line numbers refer to the code as it is after the changes described under
"Encoded" (for the entries that were encoded) and to the original code
otherwise.

## I1. `PartId`: token ids are not ordinary `Int`s

- **Invariant:** `CmdPart.partId` is a ShellCheck token id. Ids are compared
  to find the argument that follows a flag, and are used as set members. They
  must not be mixed with other integers (counts, indices, line numbers).
- **Where:** `src/Hadolint/Shell.hs` (`CmdPart`, `extractAllArgs`,
  `getAllFlags`, `getValueId`, `dropFlagArg`, `getFlagArg`).
- **How upheld today:** only `extractAllArgs` creates ids; `getValueId` returned
  `maxBound :: Int` as a "no value follows" sentinel, which was then put in the
  set of ids to drop or get.
- **What goes wrong:** `CmdPart "x" (length args)` or `CmdPart "x" lineNo`
  compiled; a rule could use `getValueId` and treat `maxBound` as a real id.
- **Encoded:** `newtype PartId = PartId Int` (constructor not exported;
  `Num` is derived so literals still work in tests, and `extractAllArgs` is the
  only place that builds one from a ShellCheck `Id`). `getValueId` now returns
  `Maybe PartId` instead of the `maxBound` sentinel. Same behaviour: the
  sentinel never matched any argument. `CmdPart "x" (length args)` is now a
  type error (`Int` is not `PartId`).

## I2. `ParsedShell` is consistent with the text it came from

- **Invariant:** `presentCommands` and `parsed` are derived from `original` by
  `parseShell`; `ParsedShell` values are only built by parsing.
- **Where:** `src/Hadolint/Shell.hs:106` (`ParsedShell`, `parseShell`),
  consumers `src/Hadolint/Rule/DL4006.hs`, `src/Hadolint/Rule/Shellcheck.hs`
  (via `Shell.shellcheck`).
- **How upheld today:** convention; the constructor was exported and
  `module Hadolint.Shell where` exported everything.
- **What goes wrong:** `Shell.ParsedShell "rm -rf /" undefined []` compiled and
  made `original` and `presentCommands` disagree, so rules that look at the
  commands and rules that look at the text (DL4006, ShellCheck) give
  contradictory answers.
- **Encoded:** `Hadolint.Shell` now has an explicit export list;
  `ParsedShell` is exported abstractly with its field accessors (`original`,
  `parsed`, `presentCommands`). `parseShell` is the only constructor. DL4006's
  positional pattern match was changed to `Shell.original`. Building a
  `ParsedShell` by hand is now a "data constructor not in scope" error.

## I3. A lint run has at least one Dockerfile

- **Invariant:** `lintIO` and `runLint` need a non-empty list of files; the
  "no Dockerfile" case is handled before.
- **Where:** `app/Main.hs:43-61`, `src/Hadolint/Lint.hs` (`lintIO`, which
  already takes `NonEmpty`), `src/Hadolint/Config/Commandline.hs`
  (`dockerfiles :: [String]`).
- **How upheld today:** `execute` checked `dockerfiles = []` and `runLint` then
  called the partial `NonEmpty.fromList`.
- **What goes wrong:** calling `runLint` from a new path without the `[]` guard
  compiled and crashed on `fromList []`.
- **Encoded:** `runLint` takes a `NonEmpty FilePath`; `execute` obtains it with
  `NonEmpty.nonEmpty` and prints the same message and exits with the same code
  otherwise. `runLint cmd [] conf` is now a type error.
  `CommandlineConfig.dockerfiles` stays a list because an empty list is a valid
  parse result (`--version` needs no file) and tests build it.

## I4. `Format.Result` is either a parse error or a list of checks

- **Invariant:** `errors` has at most one element, and when it has one, `checks`
  is empty (`toResult`); `Main.noFailure` and the formatters rely on that.
- **Where:** `src/Hadolint/Formatter/Format.hs:91-101`, `app/Main.hs:27-31`,
  all formatters.
- **How upheld today:** only `toResult` builds `Result` in the library.
- **What goes wrong:** `Result "f" (Seq.fromList [e1, e2]) failures` compiles and
  is rendered by formatters as both a syntax error and a list of findings.
- **Not encoded:** a sum type (`Either`-like) would touch every formatter and
  `test/Helpers.hs`, which builds `Result name mempty checks` positionally; the
  tests could not keep their form. Cost outweighs benefit.

## I5. Reported severities are never `DLIgnoreC`

- **Invariant:** a `CheckFailure` reaching a formatter has severity
  error/warning/info/style; `DLIgnoreC` means "drop it".
- **Where:** `src/Hadolint/Lint.hs` (`fixSeverity` filters), `Format.severityText`
  (returns `""` for ignore), `Formatter/Codeclimate.hs:104`, `app/Main.hs:27`.
- **How upheld today:** `fixSeverity` removes `DLIgnoreC` failures in
  `Lint.analyze`.
- **What goes wrong:** `Result f mempty (Seq.singleton (CheckFailure c DLIgnoreC m 1))`
  is printed with an empty severity string.
- **Not encoded:** the rules themselves (e.g. DL3057) build failures with
  `DLIgnoreC` and users may configure it; splitting the type means a second
  severity type through `Rule`, `CheckFailure`, all formatters and their tests
  (`CheckFailure` is built directly in test code and its fields must not change
  meaning).

## I6. `Acc`/`Empty` rule states: "before the first `FROM`"

- **Invariant:** many rule accumulators (`DL3002`, `DL3009`, `DL3010`, `DL3022`,
  `DL3033`, `DL3041`, `DL3042`, `DL3045`, `DL3049`, `DL3057`, `DL3059`, `DL3060`,
  `DL3066`, `Shellcheck`, ...) use an `Empty` constructor for "no stage started
  yet" and `Acc{..}` afterwards; some invent placeholder values (`scratch`,
  stage line `0`, stage index `0`) when an instruction appears before `FROM`.
  Inside `Acc`, fields have implicit relationships, e.g.
  `Shellcheck.Acc.stageOpts` has a key for `stageIdx` (`Map.update` silently does
  nothing otherwise), and the four anonymous `Set StageID` in DL3049/DL3057 have
  roles (good/silent/bad) known only by position.
- **Where:** `src/Hadolint/Rule/*.hs` (`data Acc`), `Rule/Shellcheck.hs:15-28`,
  `Rule/DL3049.hs:23`, `Rule/DL3057.hs:17`.
- **How upheld today:** each transition function handles both constructors.
- **What goes wrong:** `Acc s good bad silent` (arguments in the wrong order)
  compiles in DL3049; a transition that forgets the `Empty` case compiles with
  only a pattern-match warning.
- **Not encoded:** `Maybe`/records would only re-spell the same thing per rule and
  the placeholder behaviour is observable (it decides which findings are
  produced for Dockerfiles with no `FROM`), so rewriting 15 rules risks
  behaviour change for no checkable gain.

## I7. Stage names, image names and aliases are all `Text`

- **Invariant:** maps/sets keyed by stage name (`DL3009.stages`, `DL3060.active`,
  `DL3022.names`, `DL3045.Stage`, `DL4006.stages`, `Shellcheck.stages`) hold
  either an alias or an image name (`Image{imageName}`), depending on the code
  path. E.g. `DL3009.rememberStage` binds `Image _ als` and stores the *image
  name* in a map consulted with an *alias*.
- **Where:** the files above.
- **What goes wrong:** `Map.lookup (tag image) stages` compiles.
- **Not encoded:** names flow in and out of language-docker's types
  (`ImageAlias` is a newtype there, `imageName` is bare `Text`) and the rules
  deliberately compare an alias with an earlier image name (that is how stage
  inheritance is detected); a distinct `StageName` type would need conversions at
  every such comparison.

## I8. `LabelName` is only a synonym for `Text`

- **Invariant:** keys of `LabelSchema` are label names, not arbitrary text.
- **Where:** `src/Hadolint/Rule.hs:109`; DL3049-DL3058; `Config/Environment.hs`
  (`coerce tln :: Text`, a leftover from this being a newtype),
  `Config/Commandline.hs`.
- **What goes wrong:** `Map.insert "x:y,z" RawText schema` or an image name
  used as a key compiles.
- **Not encoded:** the rules compare against label keys from the Dockerfile
  AST (`Pairs = [(Text, Text)]`), and use the name verbatim in messages, so the
  newtype would be unwrapped at every use; the invariant has no real content
  beyond "text".

## I9. Rule codes are well-formed

- **Invariant:** `RuleCode` should look like `DLnnnn`/`SCnnnn`.
- **Where:** `src/Hadolint/Rule.hs:76`; created from raw text by
  `Pragma.hs`, `Config/Environment.hs` (`coerce`), `Config/Configuration.hs`
  (`coerce`), `Commandline.hs` (`strOption`).
- **What goes wrong:** `HADOLINT_IGNORE=` yields `[RuleCode ""]`.
- **Not encoded:** it is already a newtype; validating would reject input that is
  accepted today (unknown codes are silently ignored), which the task forbids.

## I10. Pragma rule lists are non-empty

- **Invariant:** `ruleList` uses `sepBy1`, so a parsed pragma has >= 1 code.
- **Where:** `src/Hadolint/Pragma.hs:27,36,49,62-75`.
- **How upheld today:** the parser; the folds re-check with `Just ignores@(_ : _)`.
- **Not encoded:** the lists go straight into a `Set`; the exported
  `parseIgnorePragma :: Text -> Maybe [Text]` is part of the tested API.

## I11. Stage-ignore map has a sentinel `0` and line-number keys

- **Invariant:** `stageIgnored` maps a line number to a set; lookups find the
  greatest key below the line, starting from the dummy key `0`.
- **Where:** `src/Hadolint/Process.hs:114-121`, `Pragma.stageIgnored`.
- **What goes wrong:** keys are `Int`, the same as every other integer.
- **Not encoded:** `Linenumber` is `Int` in language-docker; wrapping it only for
  this map is not worth it.

## I12. Positional configuration records and several `Bool`s

- **Invariant:** `Configuration`/`PartialConfiguration` fields are filled in
  field order; five/six adjacent `Bool`/`Maybe Bool` fields (`noFail`, `noColor`,
  `verbose`, `strictLabels`, `disableIgnorePragma`), four adjacent `[RuleCode]`
  (error/warning/info/style); `DL3050.rule :: LabelSchema -> Bool -> Rule`.
- **Where:** `Config/Configuration.hs:25-69,118-172`, `Config/Environment.hs:22-37`,
  `Config/Commandline.hs:91-107`, `Rule/DL3050.hs:8`.
- **What goes wrong:** swapping two arguments of the same type in
  `PartialConfiguration <$> ... ` (e.g. `maybeTruthy "HADOLINT_VERBOSE"` and
  `isSet "NO_COLOR"`, or the error and warning override lists) compiles.
- **Not encoded:** newtypes per flag/list would change every positional use in
  the parsers and the config tests, and the constructor is part of the public
  API.

## I13. `Command.flags` is derived from `Command.arguments`

- **Invariant:** every `flags` entry shares its `partId` with an entry of
  `arguments` (`getAllFlags`).
- **Where:** `src/Hadolint/Shell.hs` (`Command`, `parseShell`, `dropFlagArg`).
- **What goes wrong:** `Command "x" [] [CmdPart "f" 1]` compiles.
- **Not encoded:** `test/Hadolint/ShellSpec.hs` builds `Command` directly, so the
  constructor must stay public.

## I14. Output paths and formats are paired positionally

- **Where:** `src/Hadolint/Formatter.hs:61-68` (`zipWithDef`),
  `Config/Configuration.hs` (`formats`, `output`).
- **Not encoded:** two independent lists with default padding is the documented
  command-line behaviour; a pair type cannot be built from the options.

## Suspected bugs (not fixed)

- **`Ord CheckFailure` compares only `line`** (`Rule.hs:95`) while `Eq` compares
  all fields; `toResult` uses `Seq.unstableSort`, so the relative order of
  findings on the same line is not specified.
- **DL3022 accepts `COPY --from=<n>` pointing at the current stage**
  (`Rule/DL3022.hs`: `v < nameCount` where the count includes the current
  `FROM`). `FROM a` / `FROM b` / `COPY --from=1 x y` is not flagged, though stage
  1 is the one being built.
- **Codeclimate and Codacy output always exit 0** (`app/Main.hs:35-36`),
  ignoring `failureThreshold`.
- **`NO_COLOR` set to the empty string disables colour** (`Environment.isSet`),
  whereas the NO_COLOR convention asks for a non-empty value.
- **`Format.severityText` returns `""` for `DLIgnoreC`** (see I5).
- **`HADOLINT_IGNORE=`/`--ignore ""` produces an empty rule code** (I9); harmless
  but unvalidated.
