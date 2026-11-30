# Invariants in hadolint

An invariant here is a property the code relies on to be correct that the
compiler does not check: something enforced at runtime, by the order of calls
or pattern clauses, by a convention, or by a comment.

The list was written first, from reading `src/` and `app/`; the
"Encoded / Not encoded" line of each entry was added afterwards. File and line
references are to the code as it is now, after the changes. "Was" describes
the code before the change.

Summary: 31 invariants. 16 are encoded (I1, I2, I4, I5, I6, I7, I9, I14, I15,
I21, I24, I25, I26, I29, I30, I31), 15 are not (I3, I8, I10, I11, I12, I13,
I16, I17, I18, I19, I20, I22, I23, I27, I28), each with the reason. 8
suspected bugs are listed at the end and were left alone.

How the result was checked: the project builds, the 809 existing tests pass
with no change to the test code, and the binaries from before and after the
change give byte-identical stdout/stderr and the same exit code on 13,179
invocations (650 Dockerfiles taken from the test suite plus hand-written ones,
each in all ten output formats and with several option sets; command-line,
environment and config-file variants; parse errors; stdin; the inputs of the
suspected bugs, crashes included).

## Command line, configuration

### I1 — The list of Dockerfiles to lint is never empty, and linting returns one result per file

- Where: `app/Main.hs:43-53` (`runLint`), `app/Main.hs:58-63` (`execute`),
  `src/Hadolint/Lint.hs:28-34` (`lintIO`), `:54-66` (`lintEach`).
- Was upheld by: the order of the clauses of `execute` (a
  `dockerfiles = []` clause came before the one calling `runLint`, which then
  did `NonEmpty.fromList`), and by `lint` happening to return a list as long
  as its input, which `lintIO` turned back with a second `NonEmpty.fromList`.
- If broken: `NonEmpty.fromList []` throws instead of printing "Please
  provide a Dockerfile".
- **Encoded.** `runLint` takes a `NonEmpty FilePath`; `execute` gets one from
  `NonEmpty.nonEmpty`, so the emptiness check is the only way to reach
  `runLint`. `lintIO` no longer goes through a list: the new
  `Lint.lintEach` is polymorphic in a `Traversable` container and returns the
  same container, so "one result per file, non-empty in, non-empty out" is in
  its type. `lint` (lists) is `lintEach` at the list type and keeps its
  signature. Both `NonEmpty.fromList` calls are gone.

### I2 — `Configuration` and `PartialConfiguration` are built field by field; a setting must end up in its own field

- Where: `src/Hadolint/Config/Configuration.hs:44-62` (`Default`),
  `:67-92` (`applyPartialConfiguration`), `:166-189` (`Semigroup`),
  `:191-208` (`Monoid`); `src/Hadolint/Config/Commandline.hs:98-117`;
  `src/Hadolint/Config/Environment.hs:18-34`.
- Was upheld by: convention. All six places applied the constructor to 14
  positional arguments (`PartialConfiguration <$> a <*> b ...`,
  `PartialConfiguration a1 ... a14 <> PartialConfiguration b1 ... b14`).
  Five fields are `Maybe Bool` and five are `[RuleCode]`, so any permutation
  inside those groups compiled.
- If broken: e.g. `--no-fail` silently sets `no-color`, or `--error` rules are
  treated as `--warning` rules.
- **Encoded.** All six places now use record syntax, so each value is tied to
  a field name and a forgotten field is a compile error (the fields are
  strict; `-Werror=missing-fields` is also on). The `Semigroup` combines by
  selector (`rightmost partialNoFail`, `appended partialFormats`), so the two
  sides of `<>` cannot be mismatched. The command-line parser uses an
  applicative `do` (`ApplicativeDo` in `Commandline.hs` only) ending in
  `PartialConfiguration {..}`; the option order in `--help` is unchanged.
  What is left to the reader: a line such as
  `partialNoFail <- parseNoColor` still compiles, but the mistake is now on
  one line instead of in the fourth position of two distant lists.

### I3 — Precedence of configuration sources is the order of `<>`

- Where: `app/Main.hs:78` (`fromEnvironment <> fromConfigfile <> fromCommandline`),
  `src/Hadolint/Config/Configuration.hs:166-189`.
- Upheld by: convention (operand order) and the hand-written `Semigroup`.
- If broken: the environment overrides the command line, or the reverse.
- **Not encoded.** The three values have the same type on purpose. Giving
  each source its own type would only move the same one-line ordering
  decision into a function with three arguments.

### I4 — The names of the severities are the same wherever they are read or printed

- Where: `src/Hadolint/Rule.hs:42-58` (`severityName`,
  `readEitherSeverity`, `readMaybeSeverity`), `:67-68` (`Pretty`),
  `src/Hadolint/Formatter/Format.hs:115-122` (`severityText`),
  `src/Hadolint/Config/Commandline.hs:267-279` (help text, completion list).
- Was upheld by: by hand. `readEitherSeverity` and `readMaybeSeverity` were
  two full copies of the table and `Pretty` a third.
- If broken: a threshold accepted by `-t` is rejected in
  `HADOLINT_FAILURE_THRESHOLD`, or a printed name cannot be read back.
- **Encoded.** `severityName :: DLSeverity -> Text` is the only table and is
  exhaustive. `readMaybeSeverity` searches `[minBound .. maxBound]` (new
  `Enum`, `Bounded` instances) by that name, plus the alias `none`;
  `readEitherSeverity` is defined from `readMaybeSeverity`; `Pretty` uses
  `severityName`. A new severity cannot be added without naming it, and is
  then readable everywhere. Not covered: the help text and the completion
  list in `Commandline.hs` are still literals, and `Format.severityText`
  keeps its own table because it differs (`DLIgnoreC` is `""` there).

### I5 — The names of the output formats are the same wherever they are read or printed

- Where: `src/Hadolint/Formatter/Format.hs:34-63` (`OutputFormat`,
  `outputFormatName`, `Pretty`), `:87-88` (`readMaybeOutputFormat`),
  `src/Hadolint/Config/Commandline.hs:155-171` (help text, completion list).
- Was upheld by: by hand; `readMaybeOutputFormat` was a second table ending in
  a wildcard, so a new constructor gave no warning there.
- If broken: a format exists but cannot be selected.
- **Encoded.** Same scheme as I4: `outputFormatName` is the only table,
  `readMaybeOutputFormat` is derived from it through `Enum`/`Bounded`.
  Not covered: the help text and the completion list, which is already out of
  sync (S7) and so could not be derived without changing behaviour.

### I6 — The names of the label types are the same wherever they are read or printed

- Where: `src/Hadolint/Rule.hs:108-135` (`LabelType`, `labelTypeName`,
  `readEitherLabelType`), `:158-159` (`Pretty`).
- Was upheld by: by hand; two tables, the reader ending in a catch-all.
- If broken: a label type printed by `--verbose` cannot be given in
  `--require-label` or in the config file.
- **Encoded.** Same scheme as I4: `labelTypeName` is the only table; the
  reader is derived from it, plus the special case `""` for free text.

### I7 — A label schema entry (`name:type`) is parsed the same way on the command line and in the environment

- Where: `src/Hadolint/Rule.hs:137-146` (`readEitherLabelSchemaEntry`),
  `src/Hadolint/Config/Commandline.hs:285-286`,
  `src/Hadolint/Config/Environment.hs:103-105`.
- Was upheld by: two copies of the same `breakOn ":"` / `drop 1` logic
  (`Commandline.labelParser`, `Environment.convertToLabelSchema`).
- If broken: `--require-label a:url` and `HADOLINT_REQUIRE_LABELS=a:url` mean
  different things.
- **Encoded.** One function, `Rule.readEitherLabelSchemaEntry`, used by both;
  the two copies are deleted.

### I8 — The declaration order of the `DLSeverity` constructors is the severity order

- Where: `src/Hadolint/Rule.hs:21-27` (derived `Ord`), `app/Main.hs:28`
  (`Rule.severity f <= cutoff`).
- Upheld by: convention; nothing in the declaration says the order matters.
- If broken: reordering or inserting a constructor changes the exit code for
  `--failure-threshold`.
- **Not encoded.** A derived `Ord` on a five-constructor enumeration is the
  clearest way to state the order; a hand-written `compare` or a numeric rank
  would be a second table to keep in sync with the first.

### I9 — Every function over a severity gives a deliberate answer for every severity

- Where: `src/Hadolint/Formatter/Format.hs:115-122`,
  `src/Hadolint/Formatter/TTY.hs:49-56`,
  `src/Hadolint/Formatter/Codeclimate.hs:109-116`,
  `src/Hadolint/Formatter/Sarif.hs:161-166`,
  `src/Hadolint/Formatter/SonarQube.hs:100-112`, and for ShellCheck's
  severity type `src/Hadolint/Rule/Shellcheck.hs:210-216`;
  `hadolint.cabal:144-151,215-218`.
- Was upheld by: wildcard arms (`_ -> ""`, `toSeverity _ = "note"`,
  `_ -> DLErrorC`, ...) happening to be right for today's constructors.
- If broken: a new severity silently gets the fallback text in six output
  formats.
- **Encoded.** Every wildcard is replaced by the constructors it stood for,
  and `hadolint.cabal` turns `incomplete-patterns`,
  `incomplete-uni-patterns`, `incomplete-record-updates`,
  `incomplete-record-selectors` and `missing-fields` into errors for the
  library and the executable (no new dependency; the code needed no other
  change to build with them). Adding a severity now fails the build at each
  of these functions. Not covered: `Lint.fixSeverity` (`Lint.hs:82-85`) lists
  the four override severities as a chain of calls, not a match.

### I10 — The `Semigroup`/`Monoid` instances of `DLSeverity` and `OutputFormat` are "last one wins"

- Where: `src/Hadolint/Rule.hs:60-62`, `src/Hadolint/Formatter/Format.hs:65-69`;
  used through `Maybe DLSeverity` at `Configuration.hs:181`.
- Upheld by: nobody appending `mempty` on the right: with `_ <> b = b`,
  `x <> mempty` is `mempty`, not `x`, so the right-identity law does not hold.
- If broken: a generic `mconcat`/`foldMap` over these types can return
  `DLIgnoreC`/`TTY` instead of the last real value.
- **Not encoded.** The lawful fix is to drop the `Monoid` instances or to use
  `Data.Semigroup.Last`; both change the exported instances of public types,
  and the only use today (`Maybe DLSeverity`) needs just the `Semigroup`.

### I11 — `Ord CheckFailure` compares the line only and disagrees with `Eq`

- Where: `src/Hadolint/Rule.hs:92-93`; relied on by
  `src/Hadolint/Formatter/Format.hs:101` and `app/embedded.hs:56`
  (`Seq.unstableSort`), and by `src/Hadolint/Rule/Shellcheck.hs:48-52`
  (`Set.fromList` of failures).
- Upheld by: callers knowing that "equal" means "on the same line".
- If broken / consequence: a `Set` or `Map` keyed on `CheckFailure` merges
  different failures of one line. This already happens (S4).
- **Not encoded.** Replacing the instance by an explicit
  `sortOn line` would be the right encoding, but the `Set` in the Shellcheck
  rule depends on the instance for what it reports today, so removing it
  either changes the output (fixing S4) or needs code that reproduces the bug
  on purpose.

### I12 — A `Result` holds either one parse error or a list of checks sorted by line, never both

- Where: `src/Hadolint/Formatter/Format.hs:91-101` (`Result`, `toResult`),
  `app/embedded.hs:49-56` (a second copy of `toResult`), `app/Main.hs:25-29`
  (`noFailure`), all formatters.
- Upheld by: building results through `toResult`. The constructor is exported
  and used directly by the embedded build and by the tests.
- If broken: unsorted output. The formatters and `noFailure` handle any
  combination of the two fields.
- **Not encoded.** A sum type (`Either` error checks) would state it, but
  `Result (..)` is part of the public API (`Hadolint`), all ten formatters
  destructure it, and no code misbehaves when both fields are filled; the
  cost is larger than what it protects.

### I13 — `-o` paths and `-f` formats are paired by position, and the "nothing given" default applies only to the first call

- Where: `src/Hadolint/Formatter.hs:61-68` (`zipWithDef`).
- Upheld by: the order of the clauses: the three single-element clauses stop
  the recursion before it reaches the `[] []` clause, which would otherwise
  append an extra `("-", TTY)` pair.
- If broken: every run with `-o` or `-f` also prints a TTY report to stdout.
- **Not encoded.** This is a seven-line local function whose result type
  (a list of pairs) is right; the fix would be a restructuring (handle
  `[] []` once, then zip), not a type, and its behaviour is pinned by the
  comparison runs described above.

## Pragmas and the rule pipeline

### I14 — The rule list of an ignore pragma is never empty

- Where: `src/Hadolint/Pragma.hs:27-31,36-39,49-52` (the three folds),
  `:55-56` (`ruleCodes`), `:58-67` (`parse*IgnorePragma`), `:90-95`
  (`ruleList`); `src/Hadolint/Rule/DL1001.hs:17-19`.
- Was upheld by: the parser using `sepBy1`, while the type stayed `[Text]`;
  each fold re-checked with `Just ignores@(_ : _)` and had a dead `_ -> acc`
  arm for the impossible empty list.
- If broken: nothing visible (the re-check was the guard); the dead arm hid
  what the parser guarantees.
- **Encoded.** `ruleList` and the three `parse…IgnorePragma` functions return
  `NonEmpty Text` (`ruleList` is `sepBy1` written with `:|`). The folds match
  `Just`/`Nothing` and the dead arms are gone. `parseIgnorePragma` is
  exported; its only other user, DL1001, compiles unchanged.

### I15 — The lookup of the stage a line belongs to never sees an empty list

- Where: `src/Hadolint/Process.hs:115-122` (`stageIgnores`).
- Was upheld by: prepending a sentinel `0` to the list of keys before calling
  `last`.
- If broken: `last []` throws for every failure before the first `FROM`.
- **Encoded.** `IntMap.lookupLT` returns a `Maybe`, so there is no list and no
  `last`. The `Nothing` arm reproduces what the sentinel did (look up key 0).

### I16 — Pragmas are keyed by the line they apply to

- Where: `src/Hadolint/Pragma.hs:29,38` (`line + 1`: the pragma applies to
  the next line), `:40-43` (every `FROM` opens a stage keyed at its own
  line), `src/Hadolint/Process.hs:109-122` (lookups).
- Upheld by: a convention shared by two modules, on bare `Int`s.
- If broken: ignores apply to the wrong line or stage. The two sides already
  disagree in one case (S5).
- **Not encoded.** Distinct newtypes for "line of the pragma" and "line it
  applies to" would catch a missing `+ 1`, but the keys go straight into
  `IntMap`s shared with `Linenumber` from language-docker, so every use would
  need wrapping; and the one real problem here (S5) is a `<` versus `<=`,
  which such types do not catch.

### I17 — Every rule module is part of the rule chain

- Where: `src/Hadolint/Process.hs:12-84` (imports), `:140-214` (`failures`),
  `hadolint.cabal` (`exposed-modules`).
- Upheld by: by hand, in three lists. A module that is imported but not
  chained gives an unused-import warning; one that is not imported gives
  nothing.
- If broken: a rule exists, passes its own tests, and never runs.
- **Not encoded.** The compiler cannot enumerate modules; this needs a code
  generator or Template Haskell over the file system, which is more machinery
  than the list it replaces.

### I18 — A rule's code literal matches its module, and rule codes given by users name existing rules

- Where: `code = "DLxxxx"` in every `src/Hadolint/Rule/DLxxxx.hs`;
  `src/Hadolint/Rule.hs:71-78` (`RuleCode` is any text, with `IsString`);
  `src/Hadolint/Pragma.hs:97-100` (the pragma parser accepts any mix of the
  characters `DLSC0-9`); `src/Hadolint/Config/Configuration.hs:227-232`.
- Upheld by: convention.
- If broken: a typo in `--ignore`, a pragma or the config file is accepted
  and does nothing; a wrong literal makes a rule impossible to ignore under
  its documented name.
- **Not encoded.** A closed type of rule codes would reject unknown codes,
  which changes behaviour (today they are accepted), and ShellCheck's `SCnnnn`
  codes are an open set anyway.

### I19 — The checker passed to `simpleRule` returns `True` for "no problem"

- Where: `src/Hadolint/Rule.hs:196-210`; every `check` in the rule modules
  (e.g. `src/Hadolint/Rule/DL3001.hs:22-25`, where `hasInvalid` is `True`
  when nothing invalid was found).
- Upheld by: convention and the doc comment.
- If broken: a rule fires on exactly the lines it should accept.
- **Not encoded.** A two-constructor verdict type instead of `Bool` would
  encode it, but about sixty `check` functions are built from `&&`, `||`,
  `not`, `all`, `any` on `Bool`; converting them makes each rule longer and
  touches every rule for a property their tests already pin.

### I20 — Rules about `RUN` are also applied inside `ONBUILD`

- Where: `rule = dlXXXX <> onbuild dlXXXX` in most shell rules;
  `src/Hadolint/Rule.hs:282-290` (`onbuild`).
- Upheld by: remembering to write the wrapper (DL3003, DL3059 and DL4006 do
  not have it).
- If broken: `ONBUILD RUN ...` is not checked by that rule.
- **Not encoded.** Whether a rule should look inside `ONBUILD` is a per-rule
  decision; forcing it through the type would require deciding it for the
  three rules that do not, which changes results.

## Rule state

### I21 — In the `Acc | Empty` rule states, the record fields exist only in `Acc`

- Where: `src/Hadolint/Rule/DL3059.hs:25-34`,
  `src/Hadolint/Rule/Shellcheck.hs:45-46`; `hadolint.cabal:144-151`. The same
  `Acc | Empty` shape is used in DL3002, DL3009, DL3010, DL3022, DL3033,
  DL3041, DL3042, DL3045, DL3049, DL3057, DL3060, DL3066, where it was already
  consumed by pattern matching.
- Was upheld by: order of guards in DL3059 (`state st == Empty` was tested
  before `flags (state st)` and `count (state st)`), and order of clauses in
  Shellcheck (the `Empty` clause came before `opts s`).
- If broken: "No match in record selector" at runtime.
- **Encoded.** Both places now pattern match on `Acc {...}`, and
  `-Werror=incomplete-record-selectors` makes any use of a selector that is
  missing from some constructor a compile error, in every module.

### I22 — Stage-indexed maps always have an entry for the current stage

- Where: `src/Hadolint/Rule/DL3033.hs:124` and `DL3041.hs:156`
  (`Map.adjust ... stageIdx envs`), `src/Hadolint/Rule/Shellcheck.hs:128,158,188`
  (`Map.update ... stageIdx stageOpts`). In Shellcheck, `opts` must also equal
  `stageOpts ! stageIdx`.
- Upheld by: every function that builds an `Acc` inserting the key it sets as
  `stageIdx`, and updating `opts` and `stageOpts` together.
- If broken: `adjust`/`update` silently do nothing, and a later stage built
  on this one inherits stale variables or the wrong shell.
- **Not encoded.** It can be done by hiding the state behind a small module
  with "current stage" operations, but that is a rewrite of three rule state
  machines whose exact behaviour (stage numbering before the first `FROM`,
  alias lookup) is subtle; the risk of changing results outweighs the gain.

### I23 — Copies of the same logic stay the same

- Where: DL3033 / DL3041 (the whole state machine); DL3042 / DL3045
  (`Stage`, `rememberStage`); DL3009 / DL3060 (`emptyImage` at
  `DL3009.hs:106`, `scratch` at `DL3060.hs:83`, `rememberStage`,
  `rememberLine`); `stripInstallPrefix` in `DL3013.hs:124`, `DL3016.hs:79`,
  `DL3068.hs:107`; `isArchive` in `DL3010.hs:138`, `DL3020.hs:20`;
  `isWindowsAbsolute` in `DL3000.hs:22`, `DL3045.hs:86`.
- Upheld by: by hand.
- If broken: the same construct is judged differently by sibling rules.
  The two `isWindowsAbsolute` have already diverged (S1).
- **Not encoded.** Sharing is a refactoring, not a type, and the copies are
  not all identical today (the two `isVersionChar` sets and the two
  `isWindowsAbsolute` differ), so merging them changes results or fixes S1.

### I24 — `fromJust` in DL3042 is only reached for a `Just`

- Where: `src/Hadolint/Rule/DL3042.hs:115-119` (`pipNoCacheDirSet`).
- Was upheld by: guard order (`isNothing` first, then `isJust val &&` before
  `fromJust val`).
- If broken: `fromJust Nothing` throws.
- **Encoded.** One `case` on the `lookup` result; `fromJust`, `isJust` and
  `isNothing` are no longer imported.

### I25 — `Text.tail` in the flag splitter is only applied to non-empty text

- Where: `src/Hadolint/Shell.hs:266-273` (`getAllFlags`).
- Was upheld by: the guard `"-" `isPrefixOf` arg` on the same line as
  `Text.tail arg`, and `Text.drop 2` after a `"--"` prefix test.
- If broken: `Text.tail ""` throws.
- **Encoded.** The guards use `Text.stripPrefix`, which hands over the rest
  of the text only when the prefix is there; no partial function is left.

### I26 — `Text.splitOn` never returns an empty list

- Where: `src/Hadolint/Shell.hs:121-122` (`shellBasename`).
- Was upheld by: a property of `Text.splitOn` its type does not show
  (`last . Text.splitOn "/"`).
- If broken: `last []` throws.
- **Encoded.** `Text.takeWhileEnd (/= '/')`, which is total and gives the
  same segment.

## Shell commands

### I27 — `Command.flags` is derived from `Command.arguments`, and the two are linked by `partId`

- Where: `src/Hadolint/Shell.hs:44-49` (type), `:156` (the only real
  construction: `Command name allArgs (getAllFlags allArgs)`), `:266-279`
  (`getAllFlags`, `getArgsNoFlags`), `:292-311` (`dropFlagArg`, `getFlagArg`,
  `getValueId`).
- Upheld by: building commands only in `parseShell`.
- If broken: `getArgsNoFlags`, `getFlagArg`, `dropFlagArg` return the
  arguments of the wrong flag.
- **Not encoded.** A smart constructor with a hidden `Command` constructor
  would do it, but `Hadolint.Shell` exports everything, the rules pattern
  match on `Command`, and `test/Hadolint/ShellSpec.hs` builds commands whose
  flags are not derived from their arguments; the tests would have to change
  what they construct, which the task rules out.

### I28 — "This flag has no value argument" is represented as the id `maxBound`

- Where: `src/Hadolint/Shell.hs:310-311` (`getValueId`), used at `:295-298`
  and `:306-307`.
- Upheld by: no real argument ever having the id `maxBound`.
- If broken: an unrelated argument is treated as the flag's value.
- **Not encoded.** `Maybe Int` is the honest type, but the function is
  exported and the sentinel cannot collide in practice (ids come from
  ShellCheck's parser, counting up from 0); low value for an API change.

## Types from language-docker

### I29 — Patterns on library records pick the intended field

- Where: `src/Hadolint/Rule/DL3010.hs:28`, `DL3022.hs:23`, `DL3023.hs:14`,
  `DL3026.hs:22,27,33,36`, `DL3049.hs:37`, `DL3067.hs:13`, `DL3025.hs:15`,
  `DL3033.hs:147-161`, `DL3041.hs:179-193`, `DL3065.hs:15`.
- Was upheld by: counting underscores against language-docker 16:
  `CopyFlags _ _ _ _ x _`, `RunFlags m _ _`,
  `CacheOpts _ _ _ _ fi _ _ _ _`, `BindOpts _ _ fi _ _`,
  `BaseImage _ _ _ alias _`, `CheckArgs (ArgumentsText _) _ _ _ _ _`.
  `CacheOpts` has five `Maybe Text` fields and `BaseImage`'s platform is an
  alias of `Text`, so a reordering or an inserted field of the same type in
  the library would still compile.
- If broken: DL3026 checks the cache id instead of the `from` image, etc.
- **Encoded.** All of these patterns name the field
  (`CopyFlags {sourceFlag = ...}`, `CacheOpts {cFromImage = fi}`,
  `BindOpts {bFromImage = fi}`, `RunFlags {mount = m}`,
  `BaseImage {platform = Just platform}`,
  `CheckArgs {checkCommand = ArgumentsText _}`), so the compiler resolves
  them against the library's declaration.

## Formatters

### I30 — Parse errors are reported under the code `DL1000` in every format

- Where: `src/Hadolint/Formatter/Format.hs:103-106` (`parseErrorCode`), used
  at `Codacy.hs:33`, `Codeclimate.hs:88`, `Json.hs:47`, `Sarif.hs:80`,
  `SonarQube.hs:60`, `JUnit.hs:109`.
- Was upheld by: six copies of the literal `"DL1000"`.
- If broken: the same parse error has a different rule id depending on `-f`.
- **Encoded** (by a single definition rather than a type):
  `Format.parseErrorCode`, used by the six formatters.

### I31 — `--file-path-in-report` replaces the file name in the same way in every format that supports it

- Where: `src/Hadolint/Formatter/Format.hs:108-113` (`reportedFileName`),
  used at `Checkstyle.hs:78`, `Codeclimate.hs:107`, `SonarQube.hs:86`,
  `JUnit.hs:98`.
- Was upheld by: four copies of
  `if null x then fileName else getFilePath x`, with three local
  `getFilePath` functions whose `Nothing -> ""` arm was unreachable only
  because of the preceding `null` test.
- If broken: a report names an empty file, or one format ignores the option.
- **Encoded.** `Format.reportedFileName :: Maybe FilePath -> Text -> Text`
  is one `maybe`; the `Maybe` is consumed once, and the unreachable arms and
  the three helpers are deleted.

## Suspected bugs

Found while reading. Each one with an input was reproduced with the binary
built before any change, and behaves identically after the changes. None is
fixed.

### S1 — DL3000 crashes on a `WORKDIR` shorter than two characters

`src/Hadolint/Rule/DL3000.hs:22-25`: `isWindowsAbsolute` uses
`Text.index path 0` and `Text.index path 1` without checking the length (the
copy in `DL3045.hs:86-91` is total).

```dockerfile
FROM debian:11
WORKDIR a
```

`hadolint: Data.Text.Internal.Fusion.Common.index: Index too large`, exit 1,
no findings printed. `WORKDIR ""` does the same.

### S2 — DL3021 crashes on an empty quoted `COPY` target

`src/Hadolint/Rule/DL3021.hs:20-22`: the emptiness check is done before
`dropQuotes`, `Text.last` after it.

```dockerfile
FROM debian:11
COPY a b ""
```

`hadolint: Data.Text.last: empty input`, exit 1.

### S3 — DL3010 findings are dropped when another `FROM` follows

`src/Hadolint/Rule/DL3010.hs:27`: `check _ _ (From _) = emptyState Empty`
resets the whole state, including the archives already known to be extracted,
which are only turned into failures at the end of the file.

```dockerfile
FROM debian:11 AS a
COPY foo.tar /tmp/
RUN tar -xf /tmp/foo.tar
FROM debian:11
RUN true
```

No DL3010. Without the last two lines, DL3010 is reported on line 2.

### S4 — Only one ShellCheck finding is reported per `RUN`

`src/Hadolint/Rule/Shellcheck.hs:48-52` collects the findings of one `RUN` in
a `Set CheckFailure`, and `Ord CheckFailure` compares the line only
(`src/Hadolint/Rule.hs:92-93`, I11), so all findings of one instruction are
"equal" and one survives.

```dockerfile
FROM debian:11
RUN cd /tmp; echo $foo; cat `ls`
```

Only `SC2006` is reported. `SC2164`, which is reported for `RUN cd /tmp` on
its own, is missing, as are the quoting findings.

### S5 — A stage ignore pragma does not cover the `FROM` line of its stage

`src/Hadolint/Pragma.hs:38` stores the pragma at the line of the `FROM`, and
`src/Hadolint/Process.hs:120` looks up keys strictly below the failure's line.

```dockerfile
# hadolint stage ignore=DL3006
FROM debian
RUN cd /tmp
```

`DL3006` is still reported on line 2.

### S6 — The `--ignore` help text does not match the behaviour

`src/Hadolint/Config/Commandline.hs:214-215` says "If present, the ignore
list in the config file is ignored", but `Configuration.hs:177` appends the
lists. With `ignored: [DL3003]` in the config file and `--ignore DL3006`,
both rules are ignored.

### S7 — `gnu` is missing from the shell completion of `--format`

`src/Hadolint/Config/Commandline.hs:160-171`: the `completeWith` list has
nine of the ten formats (`hadolint --bash-completion-index 2
--bash-completion-word hadolint --bash-completion-word -f
--bash-completion-word ''` does not print `gnu`). See I5.

### S8 — Invalid values in `HADOLINT_FORMAT` and `HADOLINT_FAILURE_THRESHOLD` are silently dropped

`src/Hadolint/Config/Environment.hs:57-68,107-110`: `HADOLINT_FORMAT=bogus`
falls back to TTY and `HADOLINT_FAILURE_THRESHOLD=bogus` to the default,
whereas `-f bogus` and `-t bogus` are errors. This may be intended; it is
listed because the two entry points disagree.
