# Invariants in hadolint

An invariant here is a property the code relies on to be correct that the
compiler does not check: something upheld only at run time, by the order of
calls or clauses, by a convention, or by a comment.

This file was written in two steps. The list of invariants and the suspected
bugs were written first, from reading `src/` and `app/`, before any code was
changed. Then some of the invariants were encoded in types, and each entry
got an "Encoded" or "Not encoded" paragraph. Line numbers refer to the code
as it is now, after the changes.

Summary:

| ID  | Invariant                                              | Status            |
|-----|--------------------------------------------------------|-------------------|
| I1  | The list of Dockerfiles is never empty                 | Encoded           |
| I2  | Configuration fields are built in declaration order    | Encoded           |
| I3  | "Last one wins" for scalar configuration values        | Encoded           |
| I4  | Name tables of severities, formats, label types agree  | Encoded (partly)  |
| I5  | `Ord DLSeverity` is the severity ranking               | Not encoded       |
| I6  | `CheckFailure` is ordered by line only                 | Encoded           |
| I7  | A `Result` holds errors or checks, sorted              | Encoded (partly)  |
| I8  | No reported failure has severity `DLIgnoreC`           | Not encoded       |
| I9  | Outputs and formats are paired by position             | Not encoded       |
| I10 | Rule codes are free text that must match by spelling   | Not encoded       |
| I11 | A `simpleRule` check returns `True` for "fine"         | Not encoded       |
| I12 | `onbuild` only unwraps what it has filtered            | Encoded           |
| I13 | A rule must opt in to `ONBUILD` by hand                | Not encoded       |
| I14 | An ignore pragma names at least one rule               | Encoded           |
| I15 | Pragmas are keyed by line number                       | Encoded (partly)  |
| I16 | Accumulator states with an `Empty` constructor         | Encoded (partly)  |
| I17 | In `Shellcheck`, `opts` mirrors `stageOpts`            | Not encoded       |
| I18 | `Command.flags` is derived from `Command.arguments`    | Not encoded       |
| I19 | `getValueId` returns `maxBound` for "no value"         | Encoded           |
| I20 | Partial functions guarded by an earlier test           | Encoded (partly)  |
| I21 | Failures are only added in `done` when `step` resets   | Not encoded       |
| I22 | Label schema entries are parsed the same way           | Encoded           |
| I23 | Shell text is parsed with a shebang prefix             | Not encoded       |
| I24 | Rules that are near copies of each other               | Not encoded       |

How the "no change of behaviour" rule was checked is described at the end.

## Invariants

### I1. The list of Dockerfiles to lint is never empty

- Where: `app/Main.hs:43-63` (`runLint`, `execute`),
  `src/Hadolint/Lint.hs:28-60` (`lintIO`, `lintAll`),
  `src/Hadolint/Config/Commandline.hs:74` (`many (argument ...)`).
- Upheld before by: the order of the clauses of `execute`: a clause for
  `dockerfiles = []` came before the one that called `runLint`, which then
  called `NonEmpty.fromList`. In `lintIO`, by the fact that `lint` returns
  one result per input, followed by a second `NonEmpty.fromList`.
- If broken: `NonEmpty.fromList []` throws and hadolint dies with an
  exception instead of "Please provide a Dockerfile".
- **Encoded.** `execute` now calls `NonEmpty.nonEmpty` once; the `Nothing`
  branch prints the message and the `Just` branch passes the non-empty list
  to `runLint`, which takes a `NonEmpty FilePath` argument. `lintIO`
  traverses the `NonEmpty` directly and calls the new `lintAll`, whose type
  `Traversable t => Configuration -> t (..) -> t (..)` says that the result
  has the shape of the input. `lint` keeps its list type and is `lintAll` at
  lists. Both `NonEmpty.fromList` calls are gone.
  `CommandlineConfig.dockerfiles` stays a plain list: it is what the option
  parser produces and the tests compare against it.

### I2. Configuration fields are built in declaration order

- Where: `src/Hadolint/Config/Configuration.hs:25-42` and `:143-160` (the
  two records), `:49-66` (`def`), `:68-92` (`applyPartialConfiguration`),
  `:166-208` (`Semigroup`, `Monoid`), `:249-265` (`OverrideConfig`),
  `src/Hadolint/Config/Environment.hs:19-37`,
  `src/Hadolint/Config/Commandline.hs:103-118`.
- Upheld before by: convention. Six places built or took apart the 14-field
  records positionally (`PartialConfiguration <$> a <*> b <*> ...`,
  `PartialConfiguration a1 .. a14 <> PartialConfiguration b1 .. b14`), and
  each had to list the fields in the order of the `data` declaration.
- If broken: fields 5 to 9 are all `[RuleCode]` and fields 1 to 3 and 12 to
  13 are all `Maybe Bool`, so swapping two lines still compiles. `--error`
  would then feed the warning list, or `HADOLINT_NOFAIL` would set
  `verbose`, with no error anywhere.
- **Encoded.** Every one of those places now uses record syntax with field
  names. `def`, `applyPartialConfiguration`, `mempty` and the two
  `Semigroup` instances name each field. `getConfigFromEnvironment` binds
  each value to a variable with the field's name and ends in
  `PartialConfiguration {..}`. `parseConfiguration` does the same; the
  module turns on `ApplicativeDo` so that the `do` block is still an
  applicative parser (the option parser has no `Monad` instance, so a block
  that needed one would not compile). A field left out is a compile error
  (the fields are strict), and the order of the lines no longer decides
  which value goes in which field.
  Limit: the positional constructors still exist and the compiler does not
  stop new code from using them. Hiding them would mean changing the tests,
  which build both records positionally.

### I3. "Last one wins" for scalar configuration values

- Where: `src/Hadolint/Config/Configuration.hs:163-189`, `app/Main.hs:75`
  (`fromEnvironment <> fromConfigfile <> fromCommandline`).
- Upheld before by: `b <|> a` for the `Maybe Bool` fields, but for the
  failure threshold by `a14 <> b14`, which only worked because `DLSeverity`
  had a `Semigroup` instance that discards its left argument
  (`_ <> s2 = s2`). That instance came with a `Monoid` whose `mempty`
  (`DLIgnoreC`) is not an identity (`DLErrorC <> mempty == DLIgnoreC`).
  `OutputFormat` had the same pair of instances (`mempty = TTY`).
- If broken: anyone who used `mempty`, `mconcat` or `foldMap` on severities
  or formats, as the instances invited, got `DLIgnoreC` or `TTY` instead of
  the configured value. Making the instance lawful would silently have
  changed the precedence of the failure threshold.
- **Encoded.** The `Semigroup PartialConfiguration` instance has two local
  helpers with different types: `lastSet :: (PartialConfiguration -> Maybe
  x) -> Maybe x` for single values and `both :: Semigroup x =>
  (PartialConfiguration -> x) -> x` for collections. The failure threshold
  now uses `lastSet` like the other single values, which gives the same
  result as before for every input. The `Semigroup` and `Monoid` instances
  of `DLSeverity` and `OutputFormat` are removed; nothing else used them.
  The order of the three sources in `Main` is still a convention.

### I4. The name tables of `DLSeverity`, `OutputFormat` and `LabelType` agree

- Where: `src/Hadolint/Rule.hs:46-71` (`severityName`, `readByName`,
  `readEitherSeverity`, `readMaybeSeverity`, `Pretty`), `:129-162`
  (`labelTypeName`, `readEitherLabelType`, `Pretty`),
  `src/Hadolint/Formatter/Format.hs:46-78` (`outputFormatName`,
  `readMaybeOutputFormat`, `Pretty`),
  `src/Hadolint/Config/Commandline.hs:158-171` and `:269-281` (help text
  and completion lists).
- Upheld before by: convention; each name was typed out once per table.
  `readEitherSeverity` (command line, YAML) and `readMaybeSeverity`
  (environment) were two copies of the same seven clauses. Each type had a
  reader and a separate `Pretty` instance.
- If broken: a value that is printed (verbose output) cannot be read back,
  or a severity is accepted on the command line but not in
  `HADOLINT_FAILURE_THRESHOLD`. A new constructor compiled even when the
  reader had no clause for it, because the readers end in a catch-all.
- **Encoded, partly.** Each type now has one total function from
  constructor to name (`severityName`, `outputFormatName`,
  `labelTypeName`). The `Pretty` instances call it, and the readers are
  derived from it with `readByName`, which looks the text up among the
  names of all constructors (the types now derive `Enum` and `Bounded`).
  So reading is the inverse of printing by construction, and a new
  constructor only needs a line in the name function, which the
  incomplete-pattern warning asks for. The two aliases (`"none"` for
  `DLIgnoreC`, `""` for `RawText`) are one extra clause each.
  `readMaybeSeverity` is defined from `readEitherSeverity`.
  Not encoded: the help texts and `completeWith` lists in `Commandline.hs`
  are still typed out by hand. Generating them would change the help
  output, and the completion list for `--format` currently lacks `gnu`
  (suspected bug B6), which must not be fixed here.

### I5. `Ord DLSeverity` is the severity ranking

- Where: `src/Hadolint/Rule.hs:21-27` (constructor order),
  `app/Main.hs:28` (`Rule.severity f <= cutoff`).
- Upheld by: the order in which the constructors are written, most severe
  first.
- If broken: reordering the constructors changes which findings make
  hadolint exit with 1.
- **Not encoded.** The derived `Ord` is already a statement in the type
  system; the only thing not checked is that the declaration order means
  what the reader thinks. A hand-written `compare`, or a numeric rank,
  would be more code and no harder to get wrong.

### I6. `CheckFailure` is ordered by line only

- Where: `src/Hadolint/Rule.hs:87-101` (`CheckFailure`, `compareLine`),
  `:178-181` (`addFailsOnLines`), `src/Hadolint/Formatter/Format.hs:91`,
  `src/Hadolint/Rule/Shellcheck.hs:44-60`, `src/Hadolint/Rule/DL3010.hs:38`,
  `DL3049.hs:47`, `DL3057.hs:43`.
- Upheld before by: nothing. `CheckFailure` had a derived `Eq` and a
  hand-written `Ord` that compared `line` only, so that results could be
  sorted. The two disagree: different failures on one line compare `EQ`.
  Every user of the instance had to know that.
- If broken: a `Set` or `Map` keyed on `CheckFailure` keeps one failure per
  line and drops the rest. This has happened: see suspected bug B4.
- **Encoded.** The `Ord CheckFailure` instance is removed and replaced by
  the plain function `compareLine`. `toResult` sorts with
  `Seq.unstableSortBy compareLine`, which is what `Seq.unstableSort` did
  with the old instance. Without the instance, `Set CheckFailure` does not
  compile, and the compiler pointed at the four places that had one:
  - `DL3010`, `DL3049`, `DL3057` built a `Set CheckFailure` at the end of
    the file to report each collected line once. Within one of these rules
    all failures on a line are identical, so nothing was lost there. They
    now take the set of line numbers and call the new helper
    `addFailsOnLines`, which gives the same failures in the same order.
  - `Shellcheck` is the place where failures were lost (B4). To keep the
    results the same, it now says outright what the set did silently: it
    reports the last ShellCheck comment of each `RUN`, using
    `NonEmpty.last`. A comment in the code points here.

### I7. A `Result` holds parse errors or checks, never both, and its checks are sorted

- Where: `src/Hadolint/Formatter/Format.hs:81-91` (`Result`, `toResult`),
  `app/Main.hs:25-29` (`noFailure`), `app/embedded.hs:48-53`, all
  formatters.
- Upheld by: `toResult`, the only way `lint` builds a `Result`. Before,
  `embedded.hs` also built `Result`s by hand, repeating the logic of
  `toResult` including the sort.
- If broken: a `Result` with both would be reported as failed whatever the
  threshold (`noFailure`, third clause). If `embedded.hs` drifts from
  `toResult`, the web linter and `hadolint -f json` report differently.
- **Encoded, partly.** `embedded.hs` now calls `Format.toResult`, so there
  is one definition and not two that must agree. That file only builds for
  wasm, which was not available here; the changed function was typechecked
  against the library with the wasm imports stubbed out.
  Not encoded: `Result` still has two `Seq` fields. Making it hold an
  `Either` would change the public record that all nine formatters and the
  tests pattern-match and build (`Result "<string>" mempty failures`), for
  an invariant that `toResult` already upholds in one place.

### I8. No reported failure has severity `DLIgnoreC`

- Where: `src/Hadolint/Lint.hs:88-90` (`ignoreFilter`),
  `src/Hadolint/Formatter/Format.hs:100`, `Formatter/Codeclimate.hs:111`,
  `Formatter/TTY.hs:56`, `Formatter/Sarif.hs:163`,
  `Formatter/SonarQube.hs:100,106` (catch-all clauses).
- Upheld by: `fixSeverity` filtering them out before formatting. The
  formatters have catch-all clauses that print `""`, `"note"` or `"INFO"`.
- If broken: a caller that formats the output of `Hadolint.Process.run`
  directly (it is exported, and the tests call it) prints findings with an
  empty severity.
- **Not encoded.** It would take a second severity type with four
  constructors for failures that have been through `fixSeverity`, and so a
  second failure type, in every formatter and in the test helpers that
  build and inspect `CheckFailure` values. Too much churn for a catch-all clause that
  already gives a harmless answer.

### I9. Output paths and formats are paired by position, and there is always one output

- Where: `src/Hadolint/Formatter.hs:45-68` (`write`, `zipWithDef`),
  `app/Main.hs:38-39` (the exit code depends on `formats`).
- Upheld by: the seven clauses of `zipWithDef`, whose order matters; the
  shorter list is padded with `"-"` or `TTY`.
- If broken: nothing is written at all, or a format goes to the wrong file.
- **Not encoded.** The pairing comes from two independent repeatable
  options (`-o`, `-f`) that also arrive separately from the environment
  and the configuration file; a list of pairs in the configuration would
  change how those merge. Returning a `NonEmpty` from `zipWithDef` would
  state the "at least one" half, but its only caller is `mapM_`, which does
  not care.

### I10. Rule codes are free text that must match by spelling

- Where: `src/Hadolint/Rule.hs:74-84` (`RuleCode`, `IsString`), the `code =
  "DLxxxx"` line of each of the 72 `DLxxxx` modules,
  `src/Hadolint/Process.hs:140-214` (the list of rules),
  `hadolint.cabal:48-120`, `src/Hadolint/Pragma.hs:98-101` (characters
  allowed in a pragma), `src/Hadolint/Formatter/Sarif.hs:74` (the `"DL"`
  prefix decides the language).
- Upheld by: convention. Each module's code literal should equal its module
  name; each module has to be added to `Process.failures` and to the cabal
  file by hand; codes from the configuration are never checked against the
  rules that exist.
- If broken: a rule that is not added to `failures` never runs. A wrong
  literal makes a rule impossible to ignore under its documented name. A
  typo in `ignored:` or `--ignore` silently does nothing.
- **Not encoded.** A closed type of rule codes cannot hold ShellCheck's
  codes, which come from the library at run time. Rejecting unknown codes
  in the configuration would change behaviour: today they are accepted.
  Tying the literal to the module name, or building the list in
  `Process.failures` from the modules, needs Template Haskell or generated
  code, which costs more in build complexity than this buys. A test that
  compares the registered codes with the module list would be the cheap
  check, but adding tests is outside this task.

### I11. A `simpleRule` check returns `True` when the instruction is fine

- Where: `src/Hadolint/Rule.hs:207-221`, the 48 rule modules that use
  `simpleRule`.
- Upheld by: convention and the doc comment.
- If broken: a rule with the meaning inverted reports every line except the
  bad ones.
- **Not encoded.** A two-constructor type (`Pass | Fail`) would say it, but
  most checks are boolean expressions (`all`, `not . any`, `||`) and would
  each need a conversion at the end. That makes 48 modules a little harder
  to read to guard against a mistake the first test of a rule catches.

### I12. `onbuild` only unwraps what it has filtered

- Where: `src/Hadolint/Rule.hs:293-300`.
- Upheld before by: the order of two calls: `Foldl.prefilter isOnbuild
  (Foldl.premap unwrapOnbuild rule)`. `unwrapOnbuild` had a second clause
  that passed any other instruction through unchanged; it was never reached
  only because the filter ran first.
- If broken: with the two composed the other way round, or the filter
  loosened, the rule would run on every instruction a second time and
  report everything twice.
- **Encoded.** `onbuild` is now one step function with one pattern match:
  an `OnBuild i` instruction is unwrapped and given to the rule, anything
  else leaves the state alone. There is no pass-through clause and no
  order of calls to get wrong.

### I13. A rule must opt in to `ONBUILD` by hand

- Where: `rule = dlXXXX <> onbuild dlXXXX` in 32 rule modules; absent from
  the other 41, among them `DL3003`, `DL3010` and `DL4006`, which inspect
  `RUN`.
- Upheld by: convention.
- If broken: a rule silently does not look inside `ONBUILD RUN ...`.
- **Not encoded.** Whether a rule should apply inside `ONBUILD` is a
  decision per rule, and for some the answer is no. Forcing every rule to
  state it (for example a constructor argument) would touch all 73 modules
  and still not tell a right answer from a wrong one.

### I14. An ignore pragma always names at least one rule

- Where: `src/Hadolint/Pragma.hs:24-53` (the three folds), `:55-66`
  (`ruleSet`, `parseIgnorePragma` and its two siblings), `:92-96`
  (`ruleList`), `src/Hadolint/Rule/DL1001.hs:16-19`.
- Upheld before by: the parser used `sepBy1`, but returned `[Text]`, so
  every consumer matched on `Just ignores@(_ : _)`, had a dead `_ -> acc`
  clause for the empty list, and converted to `RuleCode` itself.
- If broken: the dead clauses would hide a change from `sepBy1` to `sepBy`,
  after which `# hadolint ignore=` would be accepted and mean nothing.
- **Encoded.** The pragma parsers return `NonEmpty RuleCode`, built as
  `(:|) <$> rule <*> many (separator >> rule)`, which is what `sepBy1`
  does. The three folds match on `Just`/`Nothing` only and share `ruleSet`.
  The type of the exported `parseIgnorePragma` changed from `Maybe [Text]`
  to `Maybe (NonEmpty RuleCode)`; its one other user, `DL1001`, only tests
  for `Just`.

### I15. Pragmas are keyed by line number: `line + 1` and "greatest key below"

- Where: `src/Hadolint/Pragma.hs:29,38,40-43`,
  `src/Hadolint/Process.hs:106-122`.
- Upheld by: convention. `ignored` stores the rules under the line after
  the comment; `stageIgnored` stores them under the line after the comment
  and adds an empty entry at each `FROM`; `stageIgnores` looks up the
  greatest key strictly below the line of the failure. Before, it did that
  with `last ls`, safe only because `0 :` was prepended on the line above.
- If broken: `last []` throws; an off-by-one makes pragmas apply to the
  wrong instruction (see suspected bug B5).
- **Encoded, partly.** `stageIgnores` builds the list as `0 :| [...]` and
  takes `NonEmpty.last`, so the non-emptiness is in the type. The result is
  the same for every input.
  Not encoded: the line arithmetic itself. A type for "the line a pragma
  applies to" would not catch B5, which is a wrong comparison between two
  values of that same type, and fixing B5 is not allowed here.

### I16. Accumulator states with an `Empty` constructor

- Where: `Acc = Acc {..} | Empty` in `DL3002`, `DL3009`, `DL3010`,
  `DL3033`, `DL3041`, `DL3042`, `DL3045`, `DL3049`, `DL3057`, `DL3060`,
  `DL3066`, `Shellcheck`; before the change also `DL3022` and `DL3059`.
- Upheld by: every helper having a clause for `Empty` ("no `FROM` seen
  yet") that agrees with the clause for `Acc`. Three sub-cases:
  1. Partial record selectors. `DL3059` called `flags (state st)` and
     `count (state st)`, safe only because the guard `state st == Empty`
     came first. `Shellcheck` called `opts s`, safe only because the
     `Empty` clause came first.
  2. Two representations of one state. In `DL3022`, `Empty` behaved exactly
     like `Acc 0 Set.empty` in all four helpers.
  3. `Empty` is a real, different state. For example `DL3009` and `DL3060`
     invent a `scratch` image for instructions before the first `FROM`;
     `Shellcheck.shellPragma` sets `defaultOpts` only from `Empty`
     (`Shellcheck.hs:180`).
- If broken: reordering guards in `DL3059` or clauses in `Shellcheck` gave
  "No match in record selector" at run time. A helper whose `Empty` clause
  differs from its `Acc` clause makes the rule behave differently before
  the first `FROM`.
- **Encoded, partly.**
  1. `DL3059.hs:8-12,26-32`: the state is `Maybe PreviousRun`, where
     `PreviousRun` is a single-constructor record, so its selectors are
     total. The four guards became one guard that binds `Just previous`
     and one `otherwise`. `Shellcheck.hs:55` matches `Acc {opts}` and no
     longer applies the selector `opts` to a value that might be `Empty`.
  2. `DL3022.hs:9-15`: `Empty` is removed and the rule starts from `Acc
     {count = 0, names = Set.empty}`. The four `Empty` clauses are gone.
  3. Not encoded. In the other eleven modules `Empty` either means
     something `Acc` cannot express or differs from the obvious initial
     `Acc` in a way that shows in the results (stage numbering from 0 or
     1, `Empty` staying `Empty` on some instructions). Removing it there is
     a rewrite of each rule's logic, with a real risk of changing results
     for Dockerfiles that have instructions before `FROM`, and the helpers
     already pattern-match exhaustively.

### I17. In `Shellcheck`, `opts` is the entry of `stageOpts` at `stageIdx`

- Where: `src/Hadolint/Rule/Shellcheck.hs:15-23`, `:63-201`.
- Upheld by: each of `newStage`, `addVars`, `setShell` and `shellPragma`
  updating both `opts` and `stageOpts` (`Map.update` at `stageIdx`), and
  `stageIdx` always being a key of `stageOpts`.
- If broken: a stage built `FROM` an earlier stage inherits a shell or
  variables that differ from what that stage really had.
- **Not encoded.** The clean encoding drops the `opts` field and reads it
  from the map, which turns a field access into a lookup that can fail and
  needs a default. That moves the invariant and does not remove it. The
  eight clauses are also tangled up with the `Empty` state of I16.

### I18. `Command.flags` is derived from `Command.arguments`

- Where: `src/Hadolint/Shell.hs:44-49`, `:152-158` (`parseShell`),
  `:266-278` (`getAllFlags`, `getArgsNoFlags`), `:292-325`.
- Upheld by: `parseShell` being the only place in `src/` that builds a
  `Command` from text, with `flags = getAllFlags arguments`. A flag and the
  argument it came from share a `partId`; `getArgsNoFlags`, `dropFlagArg`
  and `getFlagArg` rely on that.
- If broken: flags are taken for packages or the other way round, which
  changes the result of every version-pinning rule.
- **Not encoded.** A smart constructor with a hidden `Command` constructor
  would do it, but `dropFlagArg` produces, on purpose, a `Command` whose
  `flags` still lists flags whose value argument was removed, and the tests
  build `Command` values by hand with ids of their choosing. The module
  exports everything and has no export list to hide the constructor behind.

### I19. `getValueId` returns `maxBound` for "no value"

- Where: `src/Hadolint/Shell.hs:317-325`, used at `:295-302` and
  `:311-314`.
- Upheld before by: no token ever having id `maxBound`. For a flag that is
  the last thing on the command line, `getValueId` returned `maxBound ::
  Int`, which the callers put in a set of ids that then matched nothing.
- If broken: a caller that used the id for anything but a membership test
  would work on a nonsense number.
- **Encoded.** `getValueId` returns `Maybe Int`, and the two callers bind
  `Just valueId` in their list comprehensions, so "no value" adds nothing
  to the set. Results are the same unless a token has id `maxBound`, which
  cannot happen: ShellCheck numbers tokens upwards from a small integer.

### I20. Partial `Text`/list functions guarded by an earlier test

- Where: `src/Hadolint/Shell.hs:121-122` (`shellBasename`), `:272`
  (`getAllFlags`), `src/Hadolint/Rule/DL3042.hs:115-119`
  (`pipNoCacheDirSet`), `src/Hadolint/Rule/DL3000.hs:24`,
  `src/Hadolint/Rule/DL3021.hs:22`.
- Upheld before by: the order of guards, or a property of a library
  function: `last . Text.splitOn "/"` (safe because `splitOn` never returns
  `[]`), `Text.tail arg` after `"-" isPrefixOf arg`, `fromJust val` after
  an `isNothing` guard and an `isJust` test.
- If broken: an exception at run time. In `DL3000` and `DL3021` the guard
  is missing or tests the wrong value: suspected bugs B1 and B2.
- **Encoded, partly.** Three of the five now use total functions that give
  the same result: `shellBasename = Text.takeWhileEnd (/= '/')`;
  `Text.drop 1` for `Text.tail`; and `pipNoCacheDirSet` is a `case` on the
  `lookup` (`Nothing -> False`, `Just val -> val elem truthy`), which also
  removes two lookups of the same key.
  Not encoded: `DL3000.hs:24` and `DL3021.hs:22`. Making them total is
  exactly the fix for B1 and B2: today they crash, and afterwards they
  would report a finding or not.

### I21. A rule's failures are only added in `done` when its `step` resets the state

- Where: `src/Hadolint/Rule/DL3010.hs:26` (`check _ _ (From _) = emptyState
  Empty`), `DL3009.hs:46`, `DL3060.hs:48` (`markFailures (State _ Acc
  {..})` drops `fails`).
- Upheld by: those rules never calling `addFail` in `step`, so the
  `failures` field they throw away is always empty.
- If broken: failures found before a `FROM` are lost. In `DL3010` the
  custom state is lost too: suspected bug B3.
- **Not encoded.** The encoding is two rule constructors, one whose step
  cannot touch the failures and one whose `done` cannot drop them. That
  changes `veryCustomRule`, which seven rules use, and the visible defect
  here (B3) may not be fixed anyway.

### I22. "name:type" label schema entries are parsed the same way everywhere

- Where: `src/Hadolint/Rule.hs:143-150` (`readEitherLabelSchemaEntry`),
  `src/Hadolint/Config/Commandline.hs:289-290`,
  `src/Hadolint/Config/Environment.hs:106-108`.
- Upheld before by: two copies of the same three steps (`breakOn ":"`,
  `drop 1`, `readEitherLabelType`), one in `Commandline.labelParser` and
  one spread over `Environment.convertToPairs` and `convertToLabelSchema`.
- If broken: `--require-label a:url` and `HADOLINT_REQUIRE_LABELS=a:url`
  mean different things.
- **Encoded.** There is one function, `readEitherLabelSchemaEntry`, next to
  `readEitherLabelType`. The command line turns its `Left` into an error
  and the environment drops entries that are `Left`, as before.

### I23. Shell text is parsed with a one-line shebang prefix

- Where: `src/Hadolint/Shell.hs:148` (`"#!/bin/bash\n" <> txt`), `:103`
  (`"#!" <> shell <> "\n" <> printVars <> txt`).
- Upheld by: nothing using the line or column of a ShellCheck token or
  comment; every failure is reported on the line of the `RUN` instruction.
- If broken: positions taken from ShellCheck would be off by one line, plus
  one line per exported variable.
- **Not encoded.** No code reads those positions today, so there is nothing
  to protect yet. A wrapper type for "position inside the padded script"
  belongs with the first code that uses one.

### I24. Rules that are near copies of each other

- Where: `DL3033.hs` and `DL3041.hs` (`Acc`, `packageVersionFixed`,
  `envDefined`, `isVersionLike`, `registerEnvs`, `registerArg`, `newStage`
  are the same but for `'*'` in `isVersionChar`); `DL3042.hs` and
  `DL3045.hs` (`Stage`, `rememberStage`); `DL3009.hs:106` and
  `DL3060.hs:83` (`emptyImage`, `scratch`); `DL3000.hs:22-25` and
  `DL3045.hs:86-91` (`isWindowsAbsolute`); `stripInstallPrefix` in
  `DL3013`, `DL3016` and `DL3068`.
- Upheld by: copy and paste.
- If broken: a fix in one copy is not made in the other. This has happened:
  `DL3045.isWindowsAbsolute` is total, `DL3000.isWindowsAbsolute` crashes
  (suspected bug B1).
- **Not encoded.** This is duplication, to be removed by sharing code, not
  something a type can state. Sharing `isWindowsAbsolute` would fix B1.
  Merging `DL3033` with `DL3041` is a larger refactoring whose two copies
  already differ on purpose in one character class.

## Suspected bugs

None of these was fixed. Each was reproduced with the hadolint binary built
from the unmodified code, and behaves the same after the changes.

### B1. DL3000 crashes on a one-character or empty `WORKDIR`

`src/Hadolint/Rule/DL3000.hs:24` calls `Text.index path 0` and `Text.index
path 1` without checking the length.

    FROM debian:11
    WORKDIR a

Result: `Data.Text.Internal.Fusion.Common.index: Index too large`, exit 1,
no findings printed. `WORKDIR ""` does the same.

### B2. DL3021 crashes on an empty quoted destination

`src/Hadolint/Rule/DL3021.hs:22` tests `Text.null t` and then calls
`Text.last (dropQuotes t)`: the test is on the text with its quotes.

    FROM debian:11
    COPY a b ""

Result: `Data.Text.last: empty input`, exit 1.

### B3. DL3010 is only reported for the last stage

`src/Hadolint/Rule/DL3010.hs:26` replaces the whole state on `FROM`, which
throws away the archives already found to be extracted.

    FROM debian:11 AS a
    COPY foo.tar /tmp/
    RUN tar -xf /tmp/foo.tar
    FROM debian:11
    RUN true

Result: no findings, exit 0. Without the last two lines, line 2 gets DL3010.

### B4. At most one ShellCheck finding is reported per `RUN`

`src/Hadolint/Rule/Shellcheck.hs:44-50`. The failures of one `RUN` were
collected in a `Set CheckFailure`; the ordering compared the line only
(I6), all of them are on the same line, so the set kept one: the last. The
code now does the same thing in the open (see I6).

    FROM debian:11
    RUN echo $foo; cd /tmp; echo $bar `ls`

Result: of the ShellCheck findings only `SC2006` is reported; `SC2086`
(twice) and `SC2164` are lost. The fix is to add every element of the list
`getFailures` returns.

### B5. `# hadolint stage ignore=` misses its own `FROM` line and leaks into the next stage

`src/Hadolint/Process.hs:119` takes the greatest key strictly below the
line of the failure. For a failure on a `FROM` line that is the entry of the
previous stage.

    # hadolint stage ignore=DL3006
    FROM debian AS a
    RUN true

    FROM debian
    RUN true

Result: DL3006 is reported on line 2, where the pragma asks to ignore it,
and not reported on line 5, in a stage that has no pragma.

### B6. Shell completion for `--format` does not offer `gnu`

`src/Hadolint/Config/Commandline.hs:161-171`: the `completeWith` list has
nine of the ten formats; the help text three lines above has all ten.

    hadolint --bash-completion-index 2 --bash-completion-word hadolint \
      --bash-completion-word -f --bash-completion-word ""

Result: nine names, without `gnu`.

## Changes to the library's interface

For anyone using hadolint as a library:

- Removed instances: `Ord CheckFailure`; `Semigroup` and `Monoid` for
  `DLSeverity` and `OutputFormat`.
- Changed types: `Hadolint.Pragma.parseIgnorePragma :: Text -> Maybe
  (NonEmpty RuleCode)` (was `Maybe [Text]`); `Hadolint.Shell.getValueId ::
  Int -> [CmdPart] -> Maybe Int` (was `Int`).
- Added: `Hadolint.Rule.compareLine`, `addFailsOnLines`, `severityName`,
  `labelTypeName`, `readByName`, `readEitherLabelSchemaEntry`;
  `Hadolint.Formatter.Format.outputFormatName`; `Enum` and `Bounded` for
  `DLSeverity`, `LabelType` and `OutputFormat`.
- No change to `hadolint.cabal`, and no file under `test/` was changed.

## How "no change of behaviour" was checked

- `cabal build --enable-tests all` succeeds; the only warnings are six
  name-shadowing warnings in `DL3066.hs` that were there before.
- `cabal test`: 809 examples, 0 failures, before and after.
- The binary built from the unmodified code and the one built from the
  changed code were run side by side and their standard output, standard
  error and exit code compared:
  - 2,408 Dockerfiles (every Dockerfile-like string in the test suite, on
    its own, in runs, and after a `FROM`, plus hand-written cases for the
    code that changed and the inputs of B1 to B5), each in five
    configurations (tty, json, gnu with pragmas disabled, a label schema
    with strict labels and trusted registries, severity overrides with a
    threshold): 12,040 runs.
  - 322 further runs covering all ten output formats, `--file-path-in-
    report`, several files and several `-o`/`-f`, standard input, every
    environment variable, nine configuration files alone and combined with
    environment and command line, `--help`, `--version`, no arguments,
    invalid options, and bash completion.
  All outputs and exit codes were identical, the three crashes included.
- Not checked by running: `app/embedded.hs` (wasm only; typechecked with
  stubs, see I7).
