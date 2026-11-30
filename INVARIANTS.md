# Invariants in hadolint

Properties the code under `src/` and `app/` relies on to be correct that the
compiler did not check when this survey was made. Each entry gives the
invariant, where it lives, how it was upheld before any change, what goes
wrong if it is broken, and whether it is now encoded in the types.

File and line references are to the code as it is now, after the changes.
Where an entry is encoded, "Upheld by" describes the code before the change.

Summary:

| Encoded | Not encoded |
| --- | --- |
| I1, I2, I4, I5, I6, I7, I9, I10, I11, I13, I14, I20, I21, I28; partly I19, I27 | I3, I8, I12, I15, I16, I17, I18, I22, I23, I24, I25, I26, I29 |

Suspected bugs are listed at the end. None of them is fixed.

## Command line, linting driver, output

### I1. There is at least one Dockerfile to lint

`runLint` and `lintIO` work on a `NonEmpty` list of files, but the command
line parser produces a plain list.

- Where: `app/Main.hs:43-61` (`runLint`, `execute`),
  `src/Hadolint/Lint.hs:32-68` (`lintIO`, `lintEach`).
- Upheld by: clause order in `execute`: a `dockerfiles = []` clause came
  before the clause that called `runLint`, which did
  `NonEmpty.fromList (dockerfiles cmd)`. `lintIO` converted to a list and back
  with `NonEmpty.fromList`, relying on `lint` returning one result per input.
- If broken: `NonEmpty.fromList []` throws at runtime instead of printing
  "Please provide a Dockerfile".
- **Encoded.** `execute` matches on `NonEmpty.nonEmpty (dockerfiles cmd)` and
  `runLint` takes the `NonEmpty FilePath` that match produces, so it cannot be
  called without the check. `lintIO` no longer leaves `NonEmpty`: the new
  `lintEach` works on any `Traversable` and returns the same shape
  (`parTraversable` is what `parList` is defined as, so evaluation is
  unchanged). `lint` keeps its list type. Both `NonEmpty.fromList` calls are
  gone.

### I2. The ordering of `CheckFailure` by line is a sort key, not an ordering of failures

Failures are reported sorted by line. `CheckFailure` had an `Ord` instance
that compared only `line`, while `Eq` compares all fields. Such an instance
may only be used to sort; in a `Set` or as a `Map` key it merges all failures
on one line.

- Where: `src/Hadolint/Rule.hs:89-106` (the type and `sortFailures`),
  `src/Hadolint/Formatter/Format.hs:100` and `app/embedded.hs:52` (sorting,
  the intended use), and four rules that put failures in a `Set`:
  `src/Hadolint/Rule/Shellcheck.hs:69-75`, `DL3010.hs:40-41`, `DL3049.hs:49-50`,
  `DL3057.hs:45-46`.
- Upheld by: convention only, and not everywhere. In `DL3049` and `DL3057`
  the set was harmless (one failure per `FROM` line). In `DL3010` it merged
  the failures for several archives copied by one `COPY`. In the ShellCheck
  rule it merged all findings for a `RUN` instruction into one (bug B1).
- If broken: failures silently disappear.
- **Encoded.** The `Ord CheckFailure` instance is removed. Sorting goes
  through `Hadolint.Rule.sortFailures`, which names the key
  (`Seq.unstableSortBy` on `line`; `Seq.unstableSort` is defined as
  `unstableSortBy compare`, so the order is the same). A `Set CheckFailure`
  no longer compiles. The three DL rules now collect a `Set Linenumber` and
  build one failure per line, which is what they did before. The ShellCheck
  rule keeps its behaviour too, but now says what it does: `lastMaybe` picks
  the last finding. That is B1 made visible, not fixed. `app/embedded.hs`
  now calls `Format.toResult` instead of sorting on its own.

### I3. A `Result` holds either parse errors or checks, and the checks are sorted by line

`Result` has both an `errors` and a `checks` field, but a file either fails
to parse (one error, no checks) or parses (no errors, checks sorted by line).

- Where: `src/Hadolint/Formatter/Format.hs:90-100` (`Result`, `toResult`),
  `app/Main.hs:25-29` (`noFailure` has a clause per combination), all
  formatters (print `errors`, then `checks`, in the order found).
- Upheld by: `toResult` being the only constructor in `src/`.
  `app/embedded.hs` had its own copy of `toResult`.
- If broken: unsorted output if a caller forgets to sort; a `Result` with
  both parts is printed as both and always fails the run.
- **Not encoded.** Making `Result` a sum type (parse error or sorted checks)
  would rewrite all nine formatter modules, which today handle both fields in one
  uniform way and are correct for any combination, and it would change tests
  beyond a rename: `test/Helpers.hs` and `SonarQubeSpec.hs` build
  `Result name mempty checks` directly, with unsorted checks on purpose. The
  one real duplication is removed (see I2: `embedded.hs` uses `toResult`).

### I4. Outputs and formats are paired up, and there is always one pair

`-o` and `-f` are both repeatable. The n-th output goes with the n-th format,
the shorter list is padded with the default (`-`, `tty`), and with neither
given there is still exactly one pair.

- Where: `src/Hadolint/Formatter.hs:48-78` (`write`, `outputTargets`).
- Upheld by: clause order in `zipWithDef`. Three clauses for singleton lists
  stopped the recursion before it reached the `[] []` clause, which would
  otherwise append an extra default pair to every result.
- If broken (clauses reordered, or the singleton ones removed as
  "redundant"): every run writes one extra `tty` report to stdout.
- **Encoded.** `zipWithDef` is replaced by `outputTargets`, which returns
  `NonEmpty (FilePath, OutputFormat)`. The padding function `pair` has four
  clauses that do not overlap, so their order does not matter, and the "at
  least one" rule is a single `NonEmpty.nonEmpty` with a default.

### I5. The names of output formats agree everywhere

Each `OutputFormat` has one name, used for parsing and printing.

- Where: `src/Hadolint/Formatter/Format.hs:32-87` (`OutputFormat`,
  `outputFormatName`, `Pretty`, `readMaybeOutputFormat`),
  `src/Hadolint/Config/Commandline.hs:141-163` (help text and shell
  completion list), `src/Hadolint/Formatter.hs:34-45` (dispatch, an
  exhaustive `case`).
- Upheld by: four hand-written tables kept in step by hand.
- If broken: a format that is printed in `--verbose` output under a name the
  parser does not accept, or that cannot be selected at all.
- **Encoded** for parsing and printing. `outputFormatName` is the one table,
  a total function, so a new constructor without a name is an
  incomplete-pattern warning. `Pretty` uses it, and `readMaybeOutputFormat`
  looks the text up among `[minBound .. maxBound]` (`OutputFormat` now
  derives `Enum` and `Bounded`), so a format cannot be printable but not
  parsable. **Not encoded** for the help text and the completion list in
  `Commandline.hs`: the completion list already lacks `gnu` (bug B9), so
  generating it would change behaviour.

### I6. The names of severities agree everywhere

- Where: `src/Hadolint/Rule.hs:47-73` (`severityName`, `readMaybeSeverity`,
  `readEitherSeverity`, `Pretty`),
  `src/Hadolint/Formatter/Format.hs:109-115` (`severityText`),
  `src/Hadolint/Config/Commandline.hs:254-267` (help and completion).
- Upheld by: hand-written tables. `readEitherSeverity` and
  `readMaybeSeverity` were two copies of the same seven lines.
- If broken: `--failure-threshold` (uses `readEitherSeverity`) and
  `HADOLINT_FAILURE_THRESHOLD` (uses `readMaybeSeverity`) accept different
  words; a severity is printed under a name that cannot be read back.
- **Encoded.** `severityName` is the one table (total, so a new constructor
  is flagged). `readMaybeSeverity` is that table inverted plus the alias
  `none`; `readEitherSeverity` is defined from `readMaybeSeverity`; `Pretty`
  and `severityText` use `severityName` (`severityText` keeps its one
  deliberate difference, the empty text for `DLIgnoreC`, as an explicit
  case). Help text and completion list are left as they are, as in I5.

### I7. The names of label types agree everywhere

- Where: `src/Hadolint/Rule.hs:121-167` (`LabelType`, `labelTypeName`,
  `readEitherLabelType`, `Pretty`).
- Upheld by: two hand-written tables.
- If broken: a label type that is printed under a name that cannot be parsed.
- **Encoded**, the same way as I6: `labelTypeName` is the one table,
  `readEitherLabelType` inverts it (plus the empty text for `RawText`), and
  `Pretty` uses it.

### I8. The constructor order of `DLSeverity` is the severity order

`DLErrorC < DLWarningC < DLInfoC < DLStyleC < DLIgnoreC` through the derived
`Ord`.

- Where: `src/Hadolint/Rule.hs:21-32`, used by `app/Main.hs:28`
  (`severity f <= cutoff`).
- Upheld by: the order the constructors are written in.
- If broken: `--failure-threshold` picks the wrong failures and the exit
  code changes.
- **Not encoded.** A derived `Ord` on an enumeration is already the standard
  way to say this; a hand-written `compare` or a rank function would be a
  second table to keep in step. A comment on the type now says that the order
  is meaningful.

### I9. Configuration records are built with every value in the right field

`Configuration` and `PartialConfiguration` have 14 fields each; five are
`[RuleCode]` and five are `Bool` or `Maybe Bool`.

- Where: `src/Hadolint/Config/Configuration.hs:44-205` (`def`,
  `applyPartialConfiguration`, `Semigroup`, `mempty`),
  `src/Hadolint/Config/Commandline.hs:100-119`,
  `src/Hadolint/Config/Environment.hs:18-36`.
- Upheld by: careful reading. The records were built by position in six
  places (`Configuration False False False mempty ...`,
  `PartialConfiguration a1 a2 ... a14`, `PartialConfiguration <$> p1 <*> ...`),
  each of which had to follow the order of the record declaration. The
  compiler only caught swaps between fields of different types.
- If broken: e.g. `--error` rules silently become `--warning` rules, or
  `--no-fail` becomes `--no-color`.
- **Encoded.** All six places use record syntax, so each value is attached
  to its field by name; the fields are strict (`StrictData`), so a missing
  field is a compile error, not a warning. In `Environment.hs` the values are
  bound in `do` notation to variables named after the fields and the record
  is built with `PartialConfiguration {..}`. `Commandline.hs` does the same
  for the option parser, using `ApplicativeDo` (enabled in that module only;
  it has no other `do` block). The statements are in the old order, and the
  `--help` text and completion scripts are byte-identical.

### I10. A boolean command line flag that is absent means "not set", not `False`

The command line must yield `Nothing` for an absent flag so that the
environment and the config file can still set it.

- Where: `src/Hadolint/Config/Commandline.hs:121-139`, `:234-246` (the five
  flags), `:270-278` (`settingFlag`).
- Upheld by: a comment, and each of the five flags repeating
  `optional (flag' True ...)`.
- If broken (a flag written with `switch`): the command line always
  overrides that setting with `False`.
- **Encoded.** The pattern is one function,
  `settingFlag :: Mod FlagFields Bool -> Parser (Maybe Bool)`, and the five
  flags use it. The comment moved to that function. This removes the
  repetition, not the possibility: a new flag written as `Just <$> switch`
  still type-checks, so the function has to be known about.

### I11. `label:type` pairs are parsed the same on the command line and in the environment

- Where: `src/Hadolint/Rule.hs:147-154` (`readEitherLabelSchemaEntry`),
  `src/Hadolint/Config/Commandline.hs:283-284`,
  `src/Hadolint/Config/Environment.hs:105-109`.
- Upheld by: two copies of the same logic (`labelParser` in
  `Commandline.hs`; `convertToPairs` and `convertToLabelSchema` in
  `Environment.hs`).
- If broken: `--require-label` and `HADOLINT_REQUIRE_LABELS` accept
  different syntax.
- **Encoded**, by having one definition: both call
  `readEitherLabelSchemaEntry`.

### I12. Severity overrides are applied in a fixed order

When a rule is named in more than one override list, `error` wins over
`warning`, over `info`, over `style`.

- Where: `src/Hadolint/Lint.hs:83-87`.
- Upheld by: the order of function composition.
- If broken: a different severity for rules listed twice.
- **Not encoded.** The type-level version is one `Map RuleCode DLSeverity`
  instead of four lists. That changes `Configuration`, which the tests build
  field by field, and the `--verbose` output, which prints the four lists.

### I13. The stage-ignore lookup never looks at an empty list

- Where: `src/Hadolint/Process.hs:115-122`.
- Upheld by: `last ls`, with `ls` built as `0 : ...` one line above.
- If broken: `last []` throws.
- **Encoded.** The lookup is `IntMap.lookupLT`, which returns a `Maybe`;
  the fallback to the entry for line 0 is kept, so the result is the same
  for every input. There is no partial function left (and no list of all
  keys built per failure).

### I14. An ignore pragma names at least one rule

- Where: `src/Hadolint/Pragma.hs:55-95` (`IgnoredRules`, the parsers,
  `ruleList`), `:29`, `:38`, `:51` (the three folds).
- Upheld by: the parser using `sepBy1`. The result type was `[Text]`, so
  each of the three folds matched `Just ignores@(_ : _)` and had a fallback
  for an empty list that could not occur.
- If broken: nothing visible (an empty list was a no-op), but a reader
  cannot tell whether `# hadolint ignore=` with no rules is a real case.
- **Encoded.** The parsers return `NonEmpty RuleCode` (`ruleList` builds it
  as first rule plus `many` further ones, which is how `sepBy1` is defined).
  The folds match `Just`/`Nothing` only. Conversion to `RuleCode` happens
  once, in the parser.

### I15. The list of rules is kept in step in three places, and its order is the output order

Every rule module must be listed in `hadolint.cabal`, imported in
`Process.hs`, and added to the `<>` chain in `failures`. The order of the
chain, together with the unstable sort by line, decides the order of
failures on the same line.

- Where: `hadolint.cabal:48-120`, `src/Hadolint/Process.hs:12-87` and
  `:140-214`.
- Upheld by: convention.
- If broken: a rule that compiles and has tests of its own helpers but never
  runs; or reordered output.
- **Not encoded.** It needs code generation (Template Haskell or a
  preprocessor) to derive the chain from the module list. The types cannot
  see a module that is not mentioned.

### I16. Rule codes are free-form text

A `RuleCode` is any string (`IsString`). Each rule's `code` must match its
module name and documentation, the parse error code `DL1000` is repeated as
a literal in six formatters, and codes from the configuration and from
pragmas are never checked against the rules that exist.

- Where: `src/Hadolint/Rule.hs:76-83`; every `src/Hadolint/Rule/DL*.hs`;
  `DL1000` in `Formatter/Codacy.hs:33`, `Codeclimate.hs:83`, `JUnit.hs:108`,
  `Json.hs:46`, `Sarif.hs:79`, `SonarQube.hs:59`.
- Upheld by: convention.
- If broken: a misspelt code in a rule cannot be ignored under its
  documented name; a misspelt code in a configuration has no effect and no
  message.
- **Not encoded.** A closed type of rule codes would have to reject unknown
  codes in configurations and pragmas, which are accepted today (ShellCheck
  codes are open-ended, too). That is a behaviour change.

### I28. "File path in report" is read only after checking that it is set

- Where: `src/Hadolint/Formatter/Format.hs:102-107` (`reportedFileName`),
  used in `Checkstyle.hs:78`, `Codeclimate.hs:123`, `JUnit.hs:97`,
  `SonarQube.hs:85`.
- Upheld by: `if null x then fileName else getFilePath x`, written out in
  four formatters. `getFilePath` (three copies) had a `Nothing -> ""` case
  that was only correct because of the check before it.
- If broken (called without the check): reports with an empty file name.
- **Encoded.** One total function,
  `reportedFileName :: Maybe FilePath -> Result s e -> Text`, replaces the
  check-then-read pattern and the three copies of `getFilePath`.

## Rules

### I17. `simpleRule` checkers return `True` for "no problem"

- Where: `src/Hadolint/Rule.hs:204-218`; about 50 rules.
- Upheld by: a doc comment. Names do not always help: `hasInvalid` in
  `DL3001.hs:25` returns `True` when nothing is invalid.
- If broken: a rule that fires on every instruction except the bad ones.
- **Not encoded.** A two-constructor verdict type instead of `Bool` would
  touch every rule and each `and`/`all`/`||` in them, for a mistake that the
  first test of a new rule catches.

### I18. The "done" callback of `veryCustomRule` must return the failures collected so far

`veryCustomRule` lets a rule turn its final state into failures. Failures
added with `addFail` during the fold are lost unless the callback includes
`failures st`.

- Where: `src/Hadolint/Rule.hs:234-244`; `DL3009.hs:45-46` and
  `DL3060.hs:47-48` (drop them; correct only because these rules never call
  `addFail`); `DL3010.hs:27` (replaces the whole state on `FROM`, see B5).
- Upheld by: each rule using either `addFail` or the callback, never both.
- If broken: failures silently disappear.
- **Not encoded.** The clean fix gives the callback only the custom state
  and appends its result to the collected failures. `DL3009` and `DL3060`
  would behave the same, but the five other rules that use the callback would
  need rewriting, and `DL3010` depends on today's behaviour (B5).

### I19. Rule states with an `Empty` constructor: fields exist only after the first relevant instruction

Fourteen rules used `data Acc = Acc {..} | Empty`; thirteen still do. Every function over the
state needs an `Empty` clause, and record selectors of `Acc` are partial.

- Where: `DL3002`, `DL3009`, `DL3010`, `DL3022`, `DL3033`, `DL3041`,
  `DL3042`, `DL3045`, `DL3049`, `DL3057`, `DL3060`, `DL3066`, `Shellcheck`,
  and `DL3059.hs:8-37`.
- Upheld by: pattern matching in most rules. In `DL3059` by guard order: the
  guards used the selectors `flags (state st)` and `count (state st)`, which
  were safe only because a guard `state st == Empty` came first.
- If broken: in `DL3059`, "No match in record selector" at runtime if the
  guards are reordered.
- **Encoded for `DL3059`.** The state is `Maybe PreviousRun`, and
  `PreviousRun` has no selectors: its fields can only be reached by matching
  `Just (PreviousRun flags count)`. **Not encoded for the other rules.**
  They already match on the constructor, which the compiler checks for
  completeness. In several of them `Empty` is not the same as an `Acc` with
  empty fields (in `Shellcheck`, a shell pragma seen in the `Empty` state
  sets the default for all stages; in `DL3002`, a `USER` before any `FROM`
  is ignored), so it cannot simply be removed.

### I20. `fromJust` in DL3042 is called only after `isJust`

- Where: `src/Hadolint/Rule/DL3042.hs:115-119` (`pipNoCacheDirSet`).
- Upheld by: `isJust val && fromJust val ...` in one guard, after an
  `isNothing` guard on the same lookup.
- If broken: `fromJust Nothing` throws.
- **Encoded.** One `case` on the lookup result; no partial function.

### I21. ShellCheck rule state: the options of the current stage exist once

The state kept the shell options of the current stage twice: in `opts` and
in the `stageOpts` map under the key `stageIdx`. Both had to be updated
together, and the key had to be present.

- Where: `src/Hadolint/Rule/Shellcheck.hs:14-34` (`Acc`), `:78-110`
  (`newStage`), `:112-183` (`addVars`, `setShell`, `shellPragma`).
- Upheld by: every one of the three update functions writing both fields.
  The map was written with `Map.update`, which does nothing if the key is
  missing.
- If broken: a stage that inherits from an earlier one (`FROM builder`) gets
  stale shell options, with no error.
- **Encoded.** The map is now `earlierOpts` and holds only the stages
  before the current one; the current stage is added by `newStage`, in one
  place, when the next stage begins. `opts` is the only copy of the current
  options, so the update functions set one field and there is nothing to keep
  in step. The two branches of `newStage` (inherit or not) became one.

### I22. DL3033 and DL3041: the `envs` map has an entry for the current stage, and the two modules are copies

- Where: `src/Hadolint/Rule/DL3033.hs:13-20`, `:112-181`;
  `src/Hadolint/Rule/DL3041.hs:12-20`, `:144-213`.
- Upheld by: every constructor site inserting the key; `registerEnvs` uses
  `Map.adjust`, which does nothing if the key is missing. The two modules
  are kept alike by hand.
- If broken: `ENV` variables are forgotten, so `yum install foo-${VERSION}`
  is reported as unpinned; or a fix made in one module and not the other.
- **Not encoded.** The same redesign as I21 applies, but it is worth doing
  only together with merging the two modules into one shared stage tracker,
  and the copies have already drifted (the set of characters allowed in a
  version differs, B12). Merging them means deciding which copy is right.

### I23. Rules that track stages by name: the current stage has an entry in the map

- Where: `DL3042.hs:23-25`, `:77-113`; `DL3045.hs:22-24`, `:44-78`
  (`current` plus `Map Stage Bool`); `DL4006.hs:14-18`, `:52-65`.
- Upheld by: lookups that treat a missing key as `False`.
- If broken: nothing crashes; a missing entry reads as "not set".
- **Not encoded.** A missing entry already has a defined, harmless meaning.

### I24. `onbuild` copies of a rule only see `ONBUILD` instructions

`onbuild rule` feeds the rule the unwrapped `ONBUILD` instructions and
nothing else, so the copy starts from its initial state and never sees
`FROM`, `ENV`, `ARG`, `SHELL` or comments. It is only correct for rules that
judge one instruction at a time.

- Where: `src/Hadolint/Rule.hs:290-298`; used as `rule = x <> onbuild x` in
  32 rules, among them the stateful `DL3009`, `DL3033`, `DL3041`, `DL3042`,
  `DL3060`, `DL4001`, `Shellcheck`.
- Upheld by: nothing.
- If broken: see B6.
- **Not encoded.** `onbuild` could take only rules made by `simpleRule`
  (a separate type for stateless rules). The seven stateful rules above
  would then not compile, and making them compile means changing what they
  report for `ONBUILD` instructions.

### I29. Pragmas apply to the next line; line numbers start at 1

An `ignore` pragma on line n is stored under n + 1. The stage-ignore lookup
uses 0 as "no stage".

- Where: `src/Hadolint/Pragma.hs:29`, `:38`, `:40-43`;
  `src/Hadolint/Process.hs:109-122`.
- Upheld by: the parser's line numbers (`Linenumber` is `Int`, from
  `language-docker`).
- If broken: pragmas attach to the wrong instruction.
- **Not encoded.** The type belongs to the parser library.

## Shell handling

### I25. A `Command`'s flags are derived from its arguments and share their ids

`flags` is `getAllFlags arguments`; a flag carries the `partId` of the
argument it came from. `getArgsNoFlags`, `dropFlagArg` and `getFlagArg` join
the two lists on that id.

- Where: `src/Hadolint/Shell.hs:44-49`, `:154-158`, `:266-311`.
- Upheld by: `parseShell` being the only producer in `src/`.
- If broken: arguments wrongly treated as flag values, or the reverse.
- **Not encoded.** Hiding the constructor behind a smart constructor that
  derives the flags would do it, but `test/Hadolint/ShellSpec.hs` builds
  `Command` values by hand whose flags are not derived from their arguments
  (flag ids that no argument has). Those tests would have to be rewritten,
  not renamed.

### I26. The parts of a `ParsedShell` come from the same text

`parsed` and `presentCommands` are both computed from `original`.

- Where: `src/Hadolint/Shell.hs:51-55`, `:139-158`.
- Upheld by: `parseShell` being the only producer.
- If broken: rules that look at commands and rules that look at the text
  disagree.
- **Not encoded.** `Hadolint.Shell` has no export list and `DL4006` matches
  on the constructor. Hiding it is a wider API change than the risk
  justifies: nothing but `parseShell` builds the value.

### I27. Partial functions guarded by a check next to them

- Where and how upheld:
  - `src/Hadolint/Shell.hs:122` (`shellBasename`): was
    `last . Text.splitOn "/"`; `splitOn` never returns an empty list.
  - `src/Hadolint/Shell.hs:272`: `Text.tail arg` after the guard
    `"-" isPrefixOf arg`.
  - `src/Hadolint/Shell.hs:310-311`: `getValueId` returns `maxBound` for "no
    value"; callers rely on no argument having that id.
  - `src/Hadolint/Rule/DL3000.hs:24`: `Text.index path 0` and
    `Text.index path 1`, not guarded at all (B2).
  - `src/Hadolint/Rule/DL3021.hs:22`: `Text.last (dropQuotes t)` guarded by
    `not (Text.null t)`, which tests the text before the quotes are dropped
    (B3).
- If broken: a runtime exception that aborts the whole run.
- **Encoded for `shellBasename`**: it is `Text.takeWhileEnd (/= '/')`, the
  same result with no partial function. **Not encoded for the rest.**
  `DL3000` and `DL3021` crash today; making them total is the bug fix, which
  is out of scope (B2, B3). `Text.tail` sits directly under its guard.
  Changing `getValueId` to return `Maybe Int` is sound but changes an
  exported function for a case no real input reaches.

## Suspected bugs

Found while reading. None is fixed; the code changes keep each of them
exactly as it was. Every example was run against the unchanged build.

### B1. Only one ShellCheck finding is reported per `RUN` instruction

The ShellCheck rule collected its failures in a `Set` whose ordering
compared line numbers only (I2), so all findings for one `RUN` collapsed
into the last one. `src/Hadolint/Rule/Shellcheck.hs:64-75`.

```dockerfile
FROM debian:11
RUN echo $foo; cd /tmp; echo `ls`
```

reports `SC2006` (style) only. `SC2086` (info) and `SC2164` (warning) are
lost, which can also change the exit code under `--failure-threshold`.

### B2. DL3000 crashes on a `WORKDIR` of fewer than two characters

`isWindowsAbsolute` in `src/Hadolint/Rule/DL3000.hs:22-25` indexes characters
0 and 1 without checking the length. `DL3045.hs:86-91` has a safe copy of the
same function.

```dockerfile
FROM debian:11
WORKDIR a
```

aborts with `Data.Text.Internal.Fusion.Common.index: Index too large`.
`WORKDIR ""` does the same.

### B3. DL3021 crashes when the `COPY` destination is an empty quoted string

`src/Hadolint/Rule/DL3021.hs:20-22` checks that the text is not empty, then
drops the quotes, then takes the last character.

```dockerfile
FROM debian:11
COPY a b ""
```

aborts with `Data.Text.last: empty input`.

### B4. A stage ignore pragma does not cover its own `FROM` line

`stageIgnores` (`src/Hadolint/Process.hs:115-122`) uses the entry with the
greatest key strictly below the failure's line, and the pragma is stored
under the `FROM` line itself.

```dockerfile
# hadolint stage ignore=DL3006
FROM debian
```

still reports `DL3006` on line 2. In a later stage, a failure on the `FROM`
line is judged by the previous stage's pragma.

### B5. DL3010 forgets everything when a new stage begins

`check _ _ (From _) = emptyState Empty` (`src/Hadolint/Rule/DL3010.hs:27`)
drops the archives already found to be extracted, and failures are only
produced at the end of the file.

```dockerfile
FROM debian:11 AS a
COPY foo.tar /
RUN tar -xf foo.tar
FROM debian:11
RUN true
```

reports nothing. Without the last two lines it reports `DL3010` on line 2.

### B6. `ONBUILD` instructions are checked without the context of the Dockerfile

See I24. The `onbuild` copy of a stateful rule never sees `SHELL`, `ENV`,
`ARG`, `FROM` or pragmas.

```dockerfile
FROM mcr.microsoft.com/windows/servercore:ltsc2022
SHELL ["pwsh", "-c"]
RUN Get-Foo | % { $_ }
ONBUILD RUN Get-Foo | % { $_ }
```

Line 3 is correctly not passed to ShellCheck; line 4 is, as `/bin/sh`, and
reports `SC1083`.

```dockerfile
FROM python:3.12
ENV PIP_NO_CACHE_DIR=1
RUN pip install foo==1.0
ONBUILD RUN pip install foo==1.0
```

reports `DL3042` on line 4 but not on line 3. For the same reason `DL4001`
does not notice `RUN curl ...` followed by `ONBUILD RUN wget ...`.

### B7. A shell pragma after an `ARG` is forgotten at the next `FROM`

`shellPragma` sets the default shell for all stages only when it is the
first thing the ShellCheck rule sees (`Shellcheck.hs:158-171`). After an
`ARG`, `ENV` or `SHELL` it changes only the current stage, here the part
before the first `FROM`.

```dockerfile
ARG X=1
# hadolint shell=pwsh
FROM debian:11
RUN Get-Foo | % { $_ }
```

reports `SC1083`. With the first two lines swapped it does not.

### B8. Formats from the environment, the config file and the command line add up

`formats` is concatenated across the three sources
(`src/Hadolint/Config/Configuration.hs:76` and `:172`), so a format on the command line does not
replace one from a lower-precedence source.

```sh
HADOLINT_FORMAT=json hadolint -f tty Dockerfile
```

writes the JSON report and then the TTY report to stdout.

### B9. Shell completion for `--format` does not offer `gnu`

The `completeWith` list in `src/Hadolint/Config/Commandline.hs:151-162` has
nine of the ten formats; the help text three lines above has all ten.
Completing `hadolint -f g` offers only `gitlab_codeclimate`.

### B10. A config file that cannot be parsed is reported with `show` and then ignored

`app/Main.hs:90-96` prints the error with `hPrint`, so the message appears
as one Haskell string literal with `\n` and `\t` escapes, and linting
continues with the default configuration.

```sh
printf 'ignored: 5\n' > bad.yaml
hadolint -c bad.yaml Dockerfile
```

### B11. DL3003 is not applied to `ONBUILD RUN`

Most rules about `RUN` are `x <> onbuild x`; `DL3003`
(`src/Hadolint/Rule/DL3003.hs:7-8`) is not.

```dockerfile
FROM debian:11
RUN cd /tmp
ONBUILD RUN cd /tmp
```

reports `DL3003` for line 2 only.

### B12. DL3033 (yum) and DL3041 (dnf) disagree on what a version looks like

The two modules are copies (I22), but `isVersionChar` accepts `*` only in
`DL3041.hs:87-92`, not in `DL3033.hs:85-90`.

```dockerfile
FROM centos:7
RUN yum install -y foo-1.* && yum clean all
RUN dnf install -y foo-1.* && dnf clean all
```

reports `DL3033` for line 2 and nothing for line 3. This may be intended;
it looks like a fix applied to one copy.
