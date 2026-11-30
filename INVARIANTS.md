# Invariants in hadolint

Properties the code relies on that the compiler did not check when this survey
was made. "Where" references (file:line) are to the tree **before** the
encoding work, so that the description of how each invariant used to be upheld
can be followed; the last bullet of every entry says whether it is now
**Encoded** (and names the functions and modules that changed) or **Not
encoded** (and why).

Summary: 21 of the 35 invariants are encoded in full or in their relied-upon
part (I1–I4, I7, I11–I16, I20–I26, I28–I30); 14 are left as they are. No
behaviour was changed; the suspected bugs at the end are documented, not
fixed.

How "no behaviour change" was checked: the unit tests pass unchanged (809
examples, no test file edited), and the binary built before the changes was
compared with the one built after them — byte-identical output and exit codes
on 7,393 Dockerfiles (every snippet from the rule specs alone and in random
combinations, with and without a leading `FROM`), and on a matrix of all ten
output formats, `--file-path-in-report`, `-o` destinations, a config file,
every environment variable, overrides, thresholds, label schemas, invalid
values, `--help`, shell completion, stdin, parse errors and the crashing
inputs B1/B2.

## Entry point and lint pipeline

### I1 — `runLint` needs at least one Dockerfile
`runLint` turns the list of positional arguments into a `NonEmpty` with the
partial `NonEmpty.fromList`.

- Where: `app/Main.hs:48` (`NonEmpty.fromList $ dockerfiles cmd`),
  `app/Main.hs:55-60` (`execute`).
- Upheld by: the order of the clauses of `execute`: the
  `dockerfiles = []` clause comes before the one that calls `runLint`.
- If broken: reordering or dropping that clause makes `hadolint` with no
  arguments die with `NonEmpty.fromList: empty list` instead of printing
  "Please provide a Dockerfile".
- **Encoded.** `runLint` now takes the `NonEmpty FilePath` as an argument and `execute` obtains it with `NonEmpty.nonEmpty`, handling `Nothing` with the "Please provide a Dockerfile" message (`app/Main.hs`). There is no partial conversion left and no clause order to preserve.

### I2 — `lint` returns exactly one result per input file
`lintIO` receives a `NonEmpty` of paths, goes through plain lists and
rebuilds a `NonEmpty` with `NonEmpty.fromList`.

- Where: `src/Hadolint/Lint.hs:28-41` (`lintIO`), `:43-57` (`lint`).
- Upheld by: `lint` happens to be a list comprehension plus `fmap`, which
  preserves length.
- If broken: a `lint` that filters (e.g. skips unreadable files) crashes
  `lintIO` at runtime when nothing is left.
- **Encoded.** New `lintEach :: Traversable t => Configuration -> t (Text, Either Error Dockerfile) -> t (Result …)` in `src/Hadolint/Lint.hs`; it cannot change the number of elements, so `lintIO` maps a `NonEmpty` to a `NonEmpty` without `fromList`. `lint` keeps its list signature and is `lintEach` at lists (`parTraversable` is what `parList` is defined as).

### I3 — stage-ignore lookup calls `last` on a list kept non-empty by a sentinel
`stageIgnores` finds the closest stage start above a line with
`last (0 : [keys below the line])`, then looks the key up again.

- Where: `src/Hadolint/Process.hs:115-120`.
- Upheld by: the literal `0 :` prepended to the list, and by the convention
  that line `0` is never a key of the map (line numbers start at 1).
- If broken: removing the sentinel makes `last` crash for every failure above
  the first `FROM`; a real key `0` would be treated as a stage.
- **Encoded.** `stageIgnores` in `src/Hadolint/Process.hs` uses `IntMap.lookupLT`, which returns the closest stage start and its set, or `Nothing`. No `last`, no sentinel, no second lookup. (The old code and the new one would only differ for a `FROM` reported on line 0, which the parser never produces.)

### I4 — a parsed ignore pragma never has an empty rule list
The three pragma folds only act on a non-empty list of rule names.

- Where: `src/Hadolint/Pragma.hs:27`, `:36`, `:49` (pattern
  `Just ignores@(_ : _)`), `:84` (`ruleList = sepBy1 …`).
- Upheld by: twice at runtime — `sepBy1` in the parser and the `(_ : _)`
  pattern at each of the three use sites, which silently drop the impossible
  empty case.
- If broken: switching the parser to `sepBy` would not be noticed by the
  compiler; the folds would silently ignore `# hadolint ignore=`; a fold
  written without the `(_ : _)` guard would insert empty sets (for
  `stageIgnored` that hides the ignores of the enclosing stage).
- **Encoded.** `ruleList` and the three pragma parsers in `src/Hadolint/Pragma.hs` return `NonEmpty Text`; `parseIgnorePragma :: Text -> Maybe (NonEmpty Text)`. The `(_ : _)` re-checks in the folds are gone. The pragma spec compiles unchanged (its list literals are overloaded).

### I5 — every rule module is registered in `Process.failures`
A rule only runs if its `rule` value is part of the `<>` chain.

- Where: `src/Hadolint/Process.hs:138-212`; also the module list in
  `hadolint.cabal` and the imports at `Process.hs:12-87`.
- Upheld by: convention when adding a rule.
- If broken: a rule module that is written and tested through its own spec
  but not appended to the chain never runs in the binary; nothing warns.
- **Not encoded.** The compiler cannot see that a module exists but is not referenced; doing this in types would need a generated registry (Template Haskell over the module list or a build step), which is more machinery than the one-line convention it replaces.

### I6 — a `Result` holds either one parse error or the checks, never both
`Result` has two independent sequences, `errors` and `checks`.

- Where: `src/Hadolint/Formatter/Format.hs:91-101` (`Result`, `toResult`);
  read by `app/Main.hs:25-29` (`noFailure`) and every formatter.
- Upheld by: `toResult` being the only producer in the library (tests and
  `app/embedded.hs` build `Result` values by hand).
- If broken: nothing crashes — every consumer handles both sequences
  independently — but JUnit's `failures`/`errors` counters and the exit code
  logic in `noFailure` were written with the either/or shape in mind.
- **Not encoded.** The natural type is `Either (ParseErrorBundle s e) Failures`, but no consumer depends on the either/or shape for correctness — all of them are total over the wider type — while `Result (..)` is public API, is built positionally by the tests and by nine formatters, and would have to change in all of them.

### I7 — checks in a `Result` are sorted by line; `embedded.hs` repeats `toResult`
`toResult` sorts the failures with `Seq.unstableSort`; the WASM entry point
has its own copy of the same construction.

- Where: `src/Hadolint/Formatter/Format.hs:97-101`,
  `app/embedded.hs:49-56`.
- Upheld by: two hand-written copies kept in step.
- If broken: the online linter and the CLI report in different orders, or one
  of them stops sorting.
- **Encoded (the duplication).** `app/embedded.hs` now calls `Format.toResult` instead of repeating its body, so there is one definition of how a `Result` is built and sorted. (That executable only builds for `wasm32`; the edit was type-checked natively against a stub of `GHC.Wasm.Prim`.) **Not encoded (sortedness):** a sorted-sequence newtype would have to be threaded through every formatter and the tests construct unsorted results on purpose.

### I8 — the order of failures depends on `Ord CheckFailure` comparing lines only
`Ord CheckFailure` compares the line number and nothing else, so it disagrees
with the derived `Eq`. `Seq.unstableSort` relies on exactly this comparison
(and on the order rules are chained in `Process.failures`) to produce the
report order.

- Where: `src/Hadolint/Rule.hs:94-95`; used by `Format.hs:101`,
  `app/embedded.hs:56`, and (unintentionally) by `Set.fromList` in
  `src/Hadolint/Rule/Shellcheck.hs:49`.
- Upheld by: nobody else using the instance for anything but sorting.
- If broken: any ordered container of `CheckFailure` treats all failures of
  one line as the same element — see suspected bug B3. Changing the instance
  changes the report order.
- **Not encoded.** The honest fix is a lawful `Ord` plus `sortOn line`, but that changes which ShellCheck findings survive (B3) and possibly the order of same-line findings, i.e. behaviour.

### I9 — the constructor order of `DLSeverity` is the threshold order
`--failure-threshold` is implemented as `severity f <= cutoff` on the derived
`Ord`, i.e. on the order the constructors are written in.

- Where: `src/Hadolint/Rule.hs:20-26`, `app/Main.hs:28`.
- Upheld by: the order of the constructors in the declaration.
- If broken: reordering the constructors (e.g. alphabetically) silently
  changes exit codes.
- **Not encoded.** An explicit rank function would only move the convention from the constructor order to the numbers; the derived `Ord` is at least next to the declaration.

### I10 — failures with severity `DLIgnoreC` never reach a formatter
Rules DL1001 and DL3057 are off by default by having severity `DLIgnoreC`;
`fixSeverity` drops such failures unless an override raises them. Formatters
map "any other severity" to `""` or to their lowest level.

- Where: `src/Hadolint/Lint.hs:66-87`; `Format.hs:103-110`
  (`severityText … _ -> ""`), `Codeclimate.hs:104-111`, `TTY.hs:49-56`,
  `Sarif.hs:160-163`, `SonarQube.hs:98-106`.
- Upheld by: every caller going through `Lint.analyze` and not through
  `Process.run` directly (the unit tests do call `Process.run`).
- If broken: a library user formatting the output of `Process.run` gets
  entries with an empty severity.
- **Not encoded.** It would take two severity types (one for thresholds and defaults including "ignore", one for reported failures without it) and a conversion at `fixSeverity`; every rule module, formatter and spec mentions `DLSeverity`. Too much churn for a state that is only reachable by calling `Process.run` directly.

### I11 — every severity-to-text table covers every severity
Eight functions translate a `DLSeverity`; five of them end in a wildcard.

- Where: `Rule.hs:66-71` (`Pretty`), `Format.hs:103-110`,
  `Codeclimate.hs:104-111`, `TTY.hs:49-56`, `Sarif.hs:160-163`,
  `SonarQube.hs:98-106`, `Shellcheck.hs:209-215`.
- Upheld by: nothing; the wildcards make the tables total by default.
- If broken: a new severity level is silently rendered as `""`, `"note"`,
  `"INFO"` or `CODE_SMELL` and no warning points at the tables.
- **Encoded.** Every wildcard over `DLSeverity` was replaced by the explicit constructors: `severityText` (`Format.hs`), `severityText` (`Codeclimate.hs`), `colorizedSeverity` (`TTY.hs`), `toSeverity` (`Sarif.hs`), `toSeverity`/`toType` (`SonarQube.hs`); likewise the ShellCheck severity mapping `getDLSeverity` (`Shellcheck.hs`). With `-Wall` a new severity now produces an incomplete-pattern warning at each table.

### I12 — the two severity readers accept the same words
`readEitherSeverity` (command line, YAML) and `readMaybeSeverity`
(environment) are two copies of one table; `Pretty DLSeverity`, the
`completeWith` list and the help text repeat the names.

- Where: `src/Hadolint/Rule.hs:41-57`, `:66-71`;
  `src/Hadolint/Config/Commandline.hs:258-274`;
  `src/Hadolint/Config/Environment.hs:116-119`.
- Upheld by: editing both copies together.
- If broken: `HADOLINT_FAILURE_THRESHOLD` accepts a different set of words
  than `--failure-threshold`.
- **Encoded** for the readers and the printer: one exhaustive table `severityName :: DLSeverity -> Text` in `src/Hadolint/Rule.hs`; `readMaybeSeverity` searches it over `[minBound .. maxBound]` (plus the alias `none`), `readEitherSeverity` is defined through `readMaybeSeverity`, `Pretty` through `severityName`. `DLSeverity` gained `Enum` and `Bounded`. **Not encoded:** the `completeWith` list and help text stay literal (same reason as I13).

### I13 — the names of the output formats agree everywhere
`readMaybeOutputFormat`, `Pretty OutputFormat`, the `--format` help text, the
shell-completion list and the dispatch in `Formatter.hWrite` all enumerate the
formats.

- Where: `src/Hadolint/Formatter/Format.hs:43-53`, `:77-88`;
  `src/Hadolint/Config/Commandline.hs:145-166`;
  `src/Hadolint/Formatter.hs:32-42`.
- Upheld by: editing all of them together. Only the `case` in `hWrite` is
  checked for exhaustiveness.
- If broken: a format that can be printed (verbose config dump) but not
  parsed, or parsed but not completed — the latter is already the case, see
  B6.
- **Encoded** for reader and printer: one exhaustive table `outputFormatName` in `src/Hadolint/Formatter/Format.hs`; `readMaybeOutputFormat` searches it, `Pretty` uses it. `OutputFormat` gained `Enum` and `Bounded`. **Not encoded:** the `completeWith` list is left as written because generating it from the table would add `gnu` to the completions, which is a behaviour change (B6); the help text is prose.

### I14 — the names of the label types agree between reader and printer
- Where: `src/Hadolint/Rule.hs:121-130` (`readEitherLabelType`),
  `:142-149` (`Pretty LabelType`).
- Upheld by: editing both together.
- If broken: `--verbose` prints a label schema that cannot be fed back in.
- **Encoded.** One exhaustive table `labelTypeName` in `src/Hadolint/Rule.hs`; `readEitherLabelType` searches it (plus the alias `""` for free text), `Pretty` uses it. `LabelType` gained `Enum` and `Bounded`.

## Configuration

### I15 — `Configuration` and `PartialConfiguration` are built positionally in six places
Both records have 14 fields in the same order; five adjacent fields have type
`[RuleCode]` and five have type `Maybe Bool`/`Bool`.

- Where: `src/Hadolint/Config/Configuration.hs:44-60` (`Default`),
  `:62-79` (`applyPartialConfiguration`), `:150-167` (`Semigroup`),
  `:169-185` (`Monoid`); `src/Hadolint/Config/Commandline.hs:97-112`;
  `src/Hadolint/Config/Environment.hs:18-34`.
- Upheld by: counting positions by hand.
- If broken: swapping two same-typed positions compiles and, for example,
  turns `--error` overrides into `--warning` overrides, or
  `HADOLINT_STRICT_LABELS` into `HADOLINT_DISABLE_IGNORE_PRAGMA`.
- **Encoded.** All six sites now use record syntax, so every value is tied to its field by name, and because the fields are strict (`StrictData`) a forgotten field is a compile error: `Default Configuration`, `applyPartialConfiguration`, `Semigroup` and `Monoid PartialConfiguration` (`Configuration.hs`); `getConfigFromEnvironment` (`Environment.hs`, `do` + `PartialConfiguration {..}`); `parseConfiguration` (`Commandline.hs`, the same with `ApplicativeDo`, which keeps the parser applicative and the option order of `--help`). The constructors are unchanged, so the specs that build them positionally still compile.

### I16 — "later source wins" relies on a `Semigroup DLSeverity` that is not a lawful monoid
Partial configurations are merged with `<>`; `Maybe Bool` fields use
`b <|> a`, the failure threshold uses `a14 <> b14` and therefore the instance
`_ <> s2 = s2`. `Monoid DLSeverity` (`mempty = DLIgnoreC`) and
`Monoid OutputFormat` (`mempty = TTY`) break the right-identity law.

- Where: `src/Hadolint/Rule.hs:59-61`, `Format.hs:55-59`,
  `Configuration.hs:150-167`.
- Upheld by: nobody calling `mempty`/`mconcat` at these types.
- If broken: `mconcat [DLErrorC, mempty]` is `DLIgnoreC`; using the monoid
  for a default would switch the threshold off.
- **Encoded** where it was relied on: the `Semigroup PartialConfiguration` instance merges the failure threshold with `b <|> a` like every other optional setting, which is the same function on `Maybe DLSeverity` without going through `Semigroup DLSeverity`. **Not encoded:** the unlawful `Monoid DLSeverity` and `Monoid OutputFormat` instances remain, because removing instances from exported types is an API change; nothing in the library uses them any more.

### I17 — the merge order of configuration sources is the precedence
`fromEnvironment <> fromConfigfile <> fromCommandline`: scalars from the
right win, lists are concatenated.

- Where: `app/Main.hs:72-75`.
- Upheld by: the order of the operands.
- If broken: precedence between environment, file and flags changes
  silently.
- **Not encoded.** Precedence is the order of three operands of one expression; a type-level ordering of sources would be far heavier than the line it protects.

### I18 — optional boolean flags must not have a default
Stated in a comment: every boolean flag is `optional (flag' True …)` so that
"not given" is `Nothing` and lower-priority sources can still set it.

- Where: `src/Hadolint/Config/Commandline.hs:113-141`, `:227-243`.
- Upheld by: the comment.
- If broken: a flag written as `Just <$> switch …` always overrides the
  config file with `False`.
- **Not encoded.** `Maybe Bool` already says "may be absent"; what the comment forbids (`Just <$> switch …`) has the same type as what it asks for, so only a naming convention or a helper could help, and a helper does not stop anyone from bypassing it.

### I19 — a `RuleCode` is any text
Rule codes from the command line, environment, YAML and pragmas are wrapped
without validation; `IsString RuleCode` lets any literal be one. Sarif infers
the language from the `DL` prefix; six formatters hard-code the parse-error
code `"DL1000"`.

- Where: `src/Hadolint/Rule.hs:74-84`; `Sarif.hs:74-76`;
  `Codacy.hs:33`, `Codeclimate.hs:83`, `Json.hs:46`, `Sarif.hs:79`,
  `SonarQube.hs:58`, `JUnit.hs:108`.
- Upheld by: convention (`DLnnnn` / `SCnnnn`).
- If broken: `--ignore DL30O6` is accepted and does nothing.
- **Not encoded.** Validating rule codes (a smart constructor instead of `IsString`/`coerce`) would reject inputs that are accepted today, which is a behaviour change, and the set of valid ShellCheck codes is not known to hadolint.

## Output

### I20 — there is always at least one (destination, format) pair
`zipWithDef` pads the shorter of the two lists with defaults and returns the
single default pair when both are empty.

- Where: `src/Hadolint/Formatter.hs:52-68`.
- Upheld by: seven clauses whose order matters (the `[] [f]`, `[p] []` and
  `[p] [f]` clauses exist only to stop the recursion before it reaches the
  `[] []` clause, which would append a spurious default pair).
- If broken: reordering the clauses yields an extra `("-", TTY)` report on
  stdout, or no output at all.
- **Encoded.** `zipWithDef` is replaced by `outputTargets :: … -> NonEmpty (FilePath, OutputFormat)` in `src/Hadolint/Formatter.hs`: pad the shorter list, and fall back to the single default pair when the padded list is empty. The three clauses do not overlap, so their order no longer matters, and the type says there is always something to write.

### I21 — `filePathInReport` is tested with `null` and then unwrapped again
Four formatters write `if null m then fileName else getFilePath m`, where
`getFilePath Nothing = ""` can never be reached.

- Where: `Checkstyle.hs:77`, `:104-106`; `Codeclimate.hs:102`, `:153-158`;
  `SonarQube.hs:84`, `:108-113`; `JUnit.hs:97`.
- Upheld by: the `null` test immediately before each call.
- If broken: calling `getFilePath` without the test reports an empty file
  name.
- **Encoded.** New `reportFileName :: Maybe FilePath -> Text -> Text` in `Format.hs` (`maybe file Text.pack`), used by Checkstyle, Codeclimate, SonarQube and JUnit. The four copies of test-then-unwrap and the three unreachable `getFilePath Nothing = ""` clauses are gone.

## Rule framework

### I22 — `onbuild` filters and unwraps with two functions that must agree
`isOnbuild` selects `ONBUILD` instructions, `unwrapOnbuild` strips the
wrapper and has a fall-through clause for "anything else".

- Where: `src/Hadolint/Rule.hs:270-280`.
- Upheld by: `prefilter` running before `premap`.
- If broken: without the filter the fall-through clause feeds every plain
  instruction to the rule a second time and every failure is duplicated.
- **Encoded.** `onbuild` in `src/Hadolint/Rule.hs` wraps the step function of the fold with a single `case`: an `ONBUILD` instruction is unwrapped and passed on, anything else leaves the accumulator alone. There is no second function to keep in agreement and no fall-through clause.

### I23 — rules with a `done` callback must carry the accumulated failures through
`veryCustomRule` hands the final `State` to a callback that returns the
failures. DL3009 and DL3060 discard `failures` in their `Acc` case.

- Where: `src/Hadolint/Rule/DL3009.hs:45-46`,
  `src/Hadolint/Rule/DL3060.hs:47-48`; contrast `DL3002.hs:33-34`.
- Upheld by: the step functions of these two rules never calling `addFail`.
- If broken: a failure added in the step function is silently dropped.
- **Encoded** for the two rules that dropped them: `markFailures` in `DL3009.hs` and `DL3060.hs` now returns `fails <> …` (identical today, since `fails` is always empty there). **Not encoded** in general: `veryCustomRule` still lets a callback ignore `failures`; changing the callback to receive only the user state would alter the signature every `veryCustomRule` user is written against.

## Shell helpers

### I24 — `shellBasename` takes `last` of a split
- Where: `src/Hadolint/Shell.hs:121-122`.
- Upheld by: `Text.splitOn` never returning `[]` — a library fact the type
  `[Text]` does not show.
- If broken: none today; the partial `last` is one refactor away from a
  crash.
- **Encoded.** `shellBasename = Text.takeWhileEnd (/= '/')` (`Shell.hs`): total, same result, no list in between.

### I25 — `getAllFlags` checks a prefix, then removes it by position
`"--" isPrefixOf arg` is followed by `Text.drop 2`, `"-" isPrefixOf arg` by
the partial `Text.tail`.

- Where: `src/Hadolint/Shell.hs:266-273`.
- Upheld by: the guard directly above each use, and the guard order
  (`--` before `-`, both after the `arg == "--" || arg == "-"` clause).
- If broken: `Text.tail ""` crashes; a mismatched drop count mangles flag
  names.
- **Encoded.** `getAllFlags` uses `Text.stripPrefix` in pattern guards, so the remainder is the flag name by construction; `Text.tail` and `Text.drop 2` are gone.

### I26 — `getValueId` returns `maxBound` for "this flag has no value"
- Where: `src/Hadolint/Shell.hs:292-311` (`dropFlagArg`, `getFlagArg`,
  `getValueId`).
- Upheld by: no token ever having id `maxBound`.
- If broken: a caller that uses the id for anything but set membership (for
  example `+ 1`) overflows or matches the wrong argument.
- **Encoded.** `getValueId :: Int -> [CmdPart] -> Maybe Int`; `dropFlagArg` and `getFlagArg` collect only the `Just` ids. No sentinel value.

### I27 — `Command.flags` is derived from `Command.arguments`; `ParsedShell` fields are derived from `original`
`flags` holds the flag names found in `arguments`, linked by `partId`;
`presentCommands` is computed from `parsed`, which is computed from
`original`.

- Where: `src/Hadolint/Shell.hs:38-56`, `:139-159`, `:292-298`.
- Upheld by: `parseShell` being the only producer in the library. Both
  constructors are exported and the unit tests build `Command` values by
  hand.
- If broken: `getArgsNoFlags`, `getFlagArg` and `dropFlagArg` give wrong
  answers for a `Command` whose two lists disagree.
- **Not encoded.** Hiding the constructors behind `parseShell` is the obvious encoding, but `ShellSpec` builds `Command` values directly and rule modules pattern-match on both constructors; `dropFlagArg` also deliberately returns a `Command` whose `flags` were *not* recomputed from the remaining arguments, so a "flags are derived" smart constructor would change results.

## Individual rules

### I28 — `Empty` duplicates a neutral `Acc` value in five rules
DL3009, DL3010, DL3022, DL3060 and DL3066 have a state type `Acc … | Empty`
where every helper has one clause for `Empty` and one for `Acc`, and the
`Empty` clause computes exactly what the `Acc` clause computes for the
neutral state (empty sets/maps, count `0`, line `0`, image `scratch`).

- Where: `DL3009.hs:10-18`, `:45-67`; `DL3010.hs:13-18`, `:27-35`,
  `:85-122`; `DL3022.hs:9-12`, `:33-47`; `DL3060.hs:10-17`, `:47-65`;
  `DL3066.hs:11-18`, `:42-73`.
- Upheld by: writing each helper twice and keeping the copies equal.
- If broken: a change made to only one clause makes the rule behave
  differently depending on whether some unrelated instruction came first.
- **Encoded.** In `DL3009.hs`, `DL3010.hs`, `DL3022.hs`, `DL3060.hs` and `DL3066.hs` the `Empty` constructor is removed and the rule starts from the neutral `Acc` value (`initialAcc`, or the literal `Acc {count = 0, names = Set.empty}` in DL3022). Each helper has one clause; the duplicated `Empty` clauses, which computed the same thing, are deleted. For each rule the old `Empty` clause was checked to be equal to the remaining clause applied to the neutral value.

### I29 — DL3059 uses record selectors that do not exist for `Empty`
`flags (state st)` and `count (state st)` are partial on `Acc | Empty`.

- Where: `src/Hadolint/Rule/DL3059.hs:25-32`.
- Upheld by: guard order — `state st == Empty` is tested first.
- If broken: reordering the guards crashes on the first `RUN` with
  "No match in record selector flags".
- **Encoded.** `check` in `DL3059.hs` binds `flags` and `count` by matching `Acc {flags, count} <- state st` in the guard, so they are only in scope when the previous instruction was a `RUN`. The selectors are no longer applied to a possibly-`Empty` state. (`Empty` stays here: it means "the previous instruction was not a RUN" and has no `Acc` equivalent.)

### I30 — DL3042 calls `fromJust` after `isJust`
- Where: `src/Hadolint/Rule/DL3042.hs:115-121` (`pipNoCacheDirSet`).
- Upheld by: `&&` short-circuiting and the guard above it.
- If broken: `fromJust Nothing` crash.
- **Encoded.** `pipNoCacheDirSet` in `DL3042.hs` is a `case` on the `lookup` result; `isJust`/`fromJust`/`isNothing` are gone.

### I31 — per-stage maps must contain the current stage index
The ShellCheck rule keeps `opts` equal to `stageOpts ! stageIdx`; DL3033 and
DL3041 keep `envs ! stageIdx`. Updates use `Map.update`/`Map.adjust`, which
do nothing when the key is missing.

- Where: `src/Hadolint/Rule/Shellcheck.hs:14-22`, `:55-193`;
  `DL3033.hs:14-20`, `:112-177`; `DL3041.hs:14-20`, `:144-209`.
- Upheld by: every constructor site inserting the new index.
- If broken: `ENV`/`ARG`/`SHELL` of the stage are silently forgotten when a
  later stage inherits from it.
- **Not encoded.** The clean encoding is a non-empty stack/zipper of stages with a distinguished current element; that is a rewrite of the state handling of three rules whose `Empty` and `Acc` paths number stages differently (see I32), and an equivalence argument per rule that the compiler cannot help with.

### I32 — "no stage yet" states
DL3002, DL3042, DL3045, DL3049, DL3057, the ShellCheck rule, DL3033 and
DL3041 also have an `Empty` constructor, but there it is a state of its own:
no `Acc` value behaves the same (DL3002 ignores `USER` before the first
`FROM`; in the ShellCheck rule a shell pragma before the first `FROM` sets
the default for all stages; DL3033/DL3041 number stages differently).

- Where: `DL3002.hs:13-16`, `DL3042.hs:23-25`, `DL3045.hs:22-24`,
  `DL3049.hs:20-23`, `DL3057.hs:16-19`, `Shellcheck.hs:14-22`,
  `DL3033.hs:14-20`, `DL3041.hs:14-20`.
- Upheld by: the sum type (this part is already checked) plus, for each
  helper, a hand-written `Empty` clause.
- If broken: n/a for the sum itself; a wrong `Empty` clause changes results
  for Dockerfiles that do not start with `FROM`.
- **Not encoded** (already a sum type where it is a real state). For DL3042 and DL3045 `Empty` is observationally the same as `Acc None mempty`, but the states are not equal (the map gains an explicit `False` entry), so unlike I28 the removal is not a mechanical step; left alone.

### I33 — DL3023 stores a whole instruction that must be a `FROM`
The state is `Maybe (Instruction args)`; `aliasMustBe` answers `True` for
anything that is not a `FROM`.

- Where: `src/Hadolint/Rule/DL3023.hs:13-17`, `src/Hadolint/Rule.hs:234-241`.
- Upheld by: the only `replaceWith` being in the `From` clause.
- If broken: storing another instruction switches the rule off without
  notice.
- **Not encoded.** Storing the `BaseImage` (or just the alias) would do it, but `aliasMustBe` is an exported helper typed on `Instruction`, and the gain is one clause in a 20-line module.

### I34 — partial `Text` functions need a length check first
`Text.index path 0`, `Text.index path 1` and `Text.last` are called on text
that has passed through `dropQuotes`.

- Where: `src/Hadolint/Rule/DL3000.hs:22-25`,
  `src/Hadolint/Rule/DL3021.hs:20-22`.
- Upheld by: not upheld — see B1 and B2.
- If broken: hadolint crashes.
- **Not encoded.** Encoding it (pattern matching with `Text.uncons`/`unsnoc`) is exactly the fix for B1 and B2 and turns two crashes into reports, which is a behaviour change.

### I35 — a pragma comment applies to the line directly below it
`ignored` and `stageIgnored` store the pragma under `line + 1`;
`Process.run` looks failures up by their own line.

- Where: `src/Hadolint/Pragma.hs:27`, `:36`, `:39-41`;
  `src/Hadolint/Process.hs:104-120`.
- Upheld by: both sides using plain `Int` line numbers with the same
  convention (the line of an instruction is its first line).
- If broken: pragmas stop matching, or match the wrong instruction.
- **Not encoded.** Distinct types for "line of the pragma" and "line it applies to" would have to wrap `Linenumber` from language-docker in `CheckFailure`, `Process` and every rule; not worth it for one `+ 1`.

## Suspected bugs

None of these were fixed; each was reproduced with the binary built before
the changes, and the binary built after them behaves the same. File and line
references are, as above, to the tree before the encoding work.

### B1 — DL3000 crashes on a one-character or empty relative `WORKDIR`
`isWindowsAbsolute` (`src/Hadolint/Rule/DL3000.hs:22-25`) indexes characters
0 and 1 without checking the length.

```dockerfile
FROM debian:11
WORKDIR a
```

`hadolint: Data.Text.Internal.Fusion.Common.index: Index too large`, exit
code 1 and no report. `WORKDIR ""` crashes the same way. (DL3045 has its own
safe `isWindowsAbsolute`.)

### B2 — DL3021 crashes on an empty quoted `COPY` target
`endsWithSlash` (`src/Hadolint/Rule/DL3021.hs:20-22`) checks `Text.null` on
the raw text but calls `Text.last` on the text with quotes removed.

```dockerfile
FROM debian:11
COPY a b ""
```

`hadolint: Data.Text.last: empty input`.

### B3 — only one ShellCheck finding is reported per `RUN`
`Shellcheck.hs:48-52` collects the findings of one `RUN` in a
`Set CheckFailure`, and `Ord CheckFailure` (`Rule.hs:94-95`) compares only
the line. All findings of one instruction are "equal", so the set keeps one.

```dockerfile
FROM debian:11
RUN cd /tmp; echo $foo; ls *.txt | grep x; echo `date`
```

Only `SC2006` is reported; `SC2086`, `SC2035`, `SC2046` and `SC2164` are
lost.

### B4 — DL3010 findings of a stage are lost when another `FROM` follows
`check _ _ (From _) = emptyState Empty` (`DL3010.hs:27`) resets the whole
state, including the archives already known to have been extracted, and the
failures are only produced at the end.

```dockerfile
FROM debian:11 AS a
COPY foo.tar /tmp/
RUN tar -xf /tmp/foo.tar
FROM debian:11
RUN true
```

No DL3010. Without the last two lines DL3010 is reported on line 2.

### B5 — a stage ignore pragma does not cover the `FROM` line itself
`stageIgnores` (`Process.hs:115-120`) only considers stage starts strictly
above the failing line (`x < line`).

```dockerfile
# hadolint stage ignore=DL3006,DL3003
FROM debian
RUN cd /tmp
```

DL3003 on line 3 is suppressed, DL3006 on line 2 is still reported.

### B6 — shell completion for `--format` does not offer `gnu`
The `completeWith` list at `Commandline.hs:155-165` has nine of the ten
formats. `hadolint --bash-completion-index 2 --bash-completion-word hadolint
--bash-completion-word -f --bash-completion-word g` prints only
`gitlab_codeclimate`.

### B7 — `--ignore` does not replace the ignore list of the config file
The help text (`Commandline.hs:209-210`) says "If present, the ignore list in
the config file is ignored", but the lists are concatenated
(`Configuration.hs:158`). With a config file containing `ignored: [DL3006]`,
`hadolint -c cfg.yaml --ignore DL3003` suppresses both DL3006 and DL3003.

### B8 — DL3009 records `dockerClean` but never reads it
`rememberDockerClean` (`DL3009.hs:65-67`) sets the field when a `RUN`
disables the `docker-clean` apt hook; no code path consults it, so it cannot
have the effect it was evidently meant to have. No input shows a difference,
which is the point.

### B9 — `HADOLINT_FAILURE_THRESHOLD` with an unknown word is silently ignored
`--failure-threshold bogus` is rejected by the option parser, the same value
in the environment variable falls back to the default
(`Environment.hs:116-119`, `readMaybeSeverity`).
