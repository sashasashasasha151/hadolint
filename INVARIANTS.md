# Invariants that types could enforce

This file lists properties that the code under `src/` and `app/` relies on but
that the types did not express, and says for each one whether it is now encoded
in a type.

Conventions:

- "Where" gives locations in the tree **as it was before step 2** (the baseline).
  Where the code moved, the "Encoded" paragraph names the new location.
- "Breaks it" is a snippet that compiled against the baseline and violates the
  invariant.
- Every entry ends with either **Encoded** (the types that were added or
  changed, and the example adapted to the new code with the compiler error it
  now produces) or **Not encoded** (why not). All "now an error" snippets were
  compiled against the new code to confirm that GHC rejects them.

How step 2 was checked:

- `cabal build all` and the test suite: 809 examples, 0 failures, the same
  count as before the change. No new compiler warnings.
- Behaviour: the hadolint binary built before the change and the one built
  after it were run on 1,358 distinct Dockerfiles taken from the test specs,
  each in 17 modes (all ten output formats, severity overrides, ignore lists,
  thresholds, label schema, trusted registries, stdin, disabled pragmas), and
  on 55 command line / config file / environment variable scenarios (no
  arguments, `--version`, several files, parse errors, `-o` with files and
  `-`, more formats than destinations and the reverse, invalid options, the
  DL3000 crash). Stdout, stderr and exit code were identical in every case.
- `app/embedded.hs` only builds for wasm32; it was type-checked against a stub
  of `GHC.Wasm.Prim`.

Test code was changed only where a changed type required it:
`test/Helpers.hs` and `test/Hadolint/Formatter/SonarQubeSpec.hs` (building a
`Result`, I1/I2/I17) and `test/Hadolint/Config/CommandlineSpec.hs`
(`DockerfilePath` / `OutputFile` instead of bare strings, I3/I4). No
expectation was changed. `hadolint.cabal` only gained the new module
`Hadolint.Finding` in `exposed-modules`; no dependency was added.

Summary:

| ID  | Invariant                                                        | Status      |
|-----|------------------------------------------------------------------|-------------|
| I1  | A `Result` holds a parse error or checks, never both             | Encoded     |
| I2  | A reported failure never has severity `DLIgnoreC`                | Encoded     |
| I3  | The Dockerfile path `"-"` means stdin                            | Encoded     |
| I4  | The output path `"-"` means stdout                               | Encoded     |
| I5  | Linting runs on at least one Dockerfile                          | Encoded     |
| I6  | `lint` returns exactly one result per input                      | Encoded     |
| I7  | An ignore pragma names at least one rule, and they are rule codes| Encoded     |
| I8  | The three fields of a `ParsedShell` describe the same script     | Encoded     |
| I9  | `getValueId` returns `maxBound` for "no value"                   | Encoded     |
| I10 | DL4001 tags curl as `0` and wget as `1`                          | Encoded     |
| I11 | DL3059 reads `flags`/`count` only when the state is not `Empty`  | Encoded     |
| I12 | A trusted registry string is a wildcard pattern                  | Encoded     |
| I13 | A `Command`'s `flags` are derived from its `arguments`           | Not encoded |
| I14 | A `CmdPart` is either a raw word or a flag name                  | Not encoded |
| I15 | The prefix of a `RuleCode` says where the rule comes from        | Not encoded |
| I16 | A rule has one effective severity override                       | Not encoded |
| I17 | The checks in a `Result` are sorted by line                      | Encoded     |
| I18 | Placeholder values stand for "no stage yet" / "no alias"         | Not encoded |
| I19 | A `simpleRule` check returns `True` for "instruction is fine"    | Not encoded |
| I20 | Configuration constructors are applied in field order            | Not encoded |
| I21 | ShellCheck rule state: `opts` equals `stageOpts ! stageIdx`      | Not encoded |
| I22 | `Int` keys are line numbers of a particular kind                 | Not encoded |
| I23 | Positional sets of stages in DL3049 / DL3057 keep their roles    | Not encoded |

---

## I1. A `Result` holds a parse error or checks, never both

**Invariant.** For one Dockerfile, hadolint either failed to parse it (exactly
one `ParseErrorBundle`, no checks) or parsed it (no parse error, zero or more
checks). `Result` stores `errors :: Seq (ParseErrorBundle s e)` and
`checks :: Failures` side by side, so "both" and "several parse errors" are
representable.

**Where.**
- `src/Hadolint/Formatter/Format.hs:91-101` — the type and `toResult`, the only
  place in `src/` that builds one.
- `app/embedded.hs:49-53` — builds one by hand.
- `app/Main.hs:25-29` — `noFailure` decides the exit code with three clauses
  that assume the either/or shape (the third, catch-all clause silently treats
  "errors and checks" as a failure).
- Every formatter concatenates `errors` and `checks`:
  `Formatter/Checkstyle.hs:60-65`, `Codacy.hs:51-55`, `Codeclimate.hs:124`,
  `Gnu.hs:27-28`, `JUnit.hs:79-97` (also counts `errors`), `Json.hs:68-72`,
  `Sarif.hs:111-115`, `SonarQube.hs:79-84`, `TTY.hs:45`.

**Upheld today.** By convention: `toResult` pattern-matches on an `Either` and
fills one field with `mempty`.

**Breaks it.**

```haskell
bogus :: ParseErrorBundle Text DockerfileError -> Failures -> Result Text DockerfileError
bogus err fails = Result "Dockerfile" (Seq.fromList [err, err]) fails
-- JUnit then reports errors="2" for one file and lists checks for a file
-- that never parsed; Main.noFailure falls through to its catch-all clause.
```

**Encoded.** `Result` now has two fields, `fileName` and
`outcome :: Outcome s e`, with

```haskell
data Outcome s e = ParseFailed (ParseErrorBundle s e) | Linted SortedFindings
```

(`src/Hadolint/Formatter/Format.hs:116-143`; for `SortedFindings` see I17).
`errors` and `checks` are no
longer fields but total projections of the outcome, for the formatters that
flatten both into one list. `Main.noFailure` (`app/Main.hs:25-32`) is now two
exhaustive clauses, one per constructor, instead of two special cases and a
catch-all. `app/embedded.hs` builds the outcome directly. Tests that built a
`Result` by hand (`test/Helpers.hs`, `test/Hadolint/Formatter/SonarQubeSpec.hs`)
now write `Result name (Linted (sortByLine …))`.

The example is rejected:

```haskell
bogus err fails = Result "Dockerfile" (Seq.fromList [err, err]) fails
-- error: Couldn't match expected type: Outcome s0 e0
--        with actual type: Seq (ParseErrorBundle Text DockerfileError)
```

---

## I2. A reported failure never has severity `DLIgnoreC`

**Invariant.** `DLSeverity` has five values, but `DLIgnoreC` is not a severity
a finding can be reported with: it means "this rule is off" (as a rule's
default level, `DL1001` and `DL3057`) or "no threshold" (as
`failureThreshold`). Every `CheckFailure` that reaches a formatter or the
exit-code computation has one of the other four.

**Where.**
- `src/Hadolint/Rule.hs:20-26` — the type; `Rule.hs:87-93` — `CheckFailure`.
- `src/Hadolint/Lint.hs:65-87` — `fixSeverity` applies the overrides and then
  drops every failure whose severity is `DLIgnoreC`. This is the only guard.
- `src/Hadolint/Rule/DL1001.hs:13`, `DL3057.hs:25` — rules that emit
  `DLIgnoreC` failures by default.
- Consumers with a dead "can't happen" branch for the fifth value:
  `Formatter/Format.hs:103-110` (`severityText … _ -> ""`),
  `Formatter/Codeclimate.hs:104-111` (`_ -> ""`),
  `Formatter/TTY.hs:49-56` (`_ -> severityText s`),
  `Formatter/Sarif.hs:160-163` and `Formatter/SonarQube.hs:98-106` (wildcards
  that would report an ignored failure as `"note"` / `"INFO"`).
- `app/Main.hs:27-28` compares a failure's severity with the threshold.

**Upheld today.** Only by every caller going through `Lint.analyze`.
`Hadolint.Process.run` is exported from `Hadolint` and returns the unfiltered
failures with the same type.

**Breaks it.**

```haskell
-- skips fixSeverity; type-checks because both sides are `Failures`
doLint ast = Format.Result "Dockerfile" mempty (Hadolint.Process.run def ast)
-- JSON output then contains {"code":"DL3057","level":"", ...} for every
-- stage without a HEALTHCHECK, and the exit code becomes 1.
```

**Encoded.** New module `src/Hadolint/Finding.hs`:

```haskell
data Severity = SevError | SevWarning | SevInfo | SevStyle
data Finding  = Finding { code :: RuleCode, severity :: Severity, message :: Text, line :: Linenumber }
fromCheckFailure :: CheckFailure -> Maybe Finding   -- Nothing for DLIgnoreC
```

Rules still emit `CheckFailure`s with a `DLSeverity` (a rule's default level
can be "off", and `failureThreshold` can be "none"), so `DLSeverity`,
`CheckFailure` and the configuration types are unchanged. What changed is the
boundary: `Lint.fixSeverity` / `Lint.analyze` (`src/Hadolint/Lint.hs:71-103`)
now return `Findings`, `Outcome`'s `Linted` holds findings only, and every
formatter takes `Finding`s. Their severity functions lost the dead branch:
`Format.severityText`, `Codeclimate.severityText` and
`TTY.colorizedSeverity` are exhaustive over four constructors, and the
wildcards in `Sarif.toSeverity`, `SonarQube.toSeverity`/`toType` were spelled
out. `Main.noFailure` compares through `Finding.toDLSeverity`, which keeps
the threshold semantics (including `-t none`).

Both variants of the example are rejected:

```haskell
doLint ast = Format.Result "Dockerfile" (Format.Linted (sortByLine (Hadolint.Process.run def ast)))
-- error: Couldn't match type ‘CheckFailure’ with ‘Finding’

ignored = Finding "DL3057" DLIgnoreC "`HEALTHCHECK` instruction missing." 1
-- error: Couldn't match expected type ‘Severity’ with actual type ‘DLSeverity’
```

Test code: `test/Helpers.hs` converts the `[CheckFailure]` lists of the
formatter specs with `mapMaybe fromCheckFailure` (none of them uses
`DLIgnoreC`, so nothing is dropped), and its diagnostic printer falls back to
`show` for a failure that is not a finding.

---

## I3. The Dockerfile path `"-"` means stdin

**Invariant.** Among the positional arguments, the string `"-"` is not a file
name; it means "read the Dockerfile from standard input". The value travels as
a plain `String`/`FilePath` from the command line parser to the place that
finally interprets it.

**Where.**
- `src/Hadolint/Config/Commandline.hs:45,72` — `dockerfiles :: [String]`.
- `app/Main.hs:48-51` — passed on as `NonEmpty FilePath`.
- `src/Hadolint/Lint.hs:28-42` — `parseFile "-"` is where the sentinel is
  finally recognised.

**Upheld today.** A string comparison in one `where` clause. Anything that
handles the paths before that (normalising, making absolute, checking
existence) has to remember the special case.

**Breaks it.**

```haskell
-- a plausible "improvement" in Main.runLint that compiles today
files' <- traverse System.Directory.makeAbsolute files   -- "-" becomes "/cwd/-"
res <- Hadolint.lintIO conf files'                        -- stdin is never read
```

**Encoded.** `data DockerfileSource = Stdin | DockerfilePath FilePath`
(`src/Hadolint/Lint.hs:30-39`). The string is interpreted once, where it is
read: the argument reader in `Config/Commandline.hs:77-82` applies
`readDockerfileSource` (`"-"` → `Stdin`), so `dockerfiles` is a
`[DockerfileSource]` and `lintIO` takes a `NonEmpty DockerfileSource` and
pattern-matches on the constructor. Behaviour is unchanged: `-` still reads
stdin, and the result for stdin is still named `"-"`. The constructors are
exported (the command line specs need them), so `DockerfilePath "-"` can be
written by hand; what is gone is the possibility of treating the sentinel as
a path by accident.

```haskell
files' <- traverse System.Directory.makeAbsolute files
-- error: Couldn't match type ‘DockerfileSource’ with ‘[Char]’
```

---

## I4. The output path `"-"` means stdout

**Invariant.** In the list of `--output` destinations the string `"-"` means
standard output, and it is also the default destination when there are more
formats than destinations.

**Where.**
- `src/Hadolint/Config/Commandline.hs:47,87-95` — `output :: [FilePath]`.
- `src/Hadolint/Formatter.hs:45-68` — `write` compares with `"-"`, and
  `zipWithDef "-" TTY` pads with the sentinel.

**Upheld today.** Two string literals that have to agree.

**Breaks it.**

```haskell
ziplist = zipWithDef "" TTY paths formats
-- compiles; hadolint without -o now calls withFile "" WriteMode and dies
-- with "openFile: does not exist" instead of printing to the terminal.
```

**Encoded.** `data Destination = Stdout | OutputFile FilePath`
(`src/Hadolint/Formatter/Format.hs:103-112`). The `-o` option reader applies
`readDestination` (`Config/Commandline.hs`, `parseOutput`), `output` is a
`[Destination]`, and `Formatter.write` / `zipWithDef`
(`src/Hadolint/Formatter.hs:48-71`) take `Destination`s, pad with `Stdout`
and match on the constructor. `-o -` still means stdout.

```haskell
ziplist = zipWithDef "" TTY paths formats
-- error: No instance for ‘IsString Destination’ arising from the literal ‘""’
```

---

## I5. Linting runs on at least one Dockerfile

**Invariant.** `runLint` is only reached with a non-empty list of Dockerfiles.

**Where.**
- `app/Main.hs:48` — `NonEmpty.fromList $ dockerfiles cmd` (partial).
- `app/Main.hs:55-60` — `execute` has a clause for `dockerfiles = []` that
  prints "Please provide a Dockerfile" *before* the clause that calls
  `runLint`.

**Upheld today.** By the order of the clauses of `execute`; `runLint` itself
takes the whole `CommandlineConfig` and trusts its caller.

**Breaks it.**

```haskell
main = do
  ...
  runLint invokedWith runningConfig   -- instead of `execute`; compiles
-- `hadolint` with no arguments now dies with
-- "NonEmpty.fromList: empty list" instead of the friendly message.
```

**Encoded.** `runLint` now takes the files as an argument of type
`NonEmpty DockerfileSource` (`app/Main.hs:46-56`), and `execute` obtains that
value with `NonEmpty.nonEmpty`, printing "Please provide a Dockerfile" in the
`Nothing` case (`app/Main.hs:58-64`). The partial `NonEmpty.fromList` is gone
and `runLint` can not be called without a proof of non-emptiness.
`--version` is still handled first.

```haskell
runLint (dockerfiles invokedWith) invokedWith runningConfig
-- error: Couldn't match expected type: NonEmpty DockerfileSource
--        with actual type: [DockerfileSource]
```

---

## I6. `lint` returns exactly one result per input

**Invariant.** `lint` maps each parsed file to one `Result`, in order, so that
a non-empty list of inputs gives a non-empty list of results.

**Where.**
- `src/Hadolint/Lint.hs:33-34` — `lintIO` converts its `NonEmpty` argument to a
  list, calls `lint`, and converts back with the partial `NonEmpty.fromList`.
- `src/Hadolint/Lint.hs:44-57` — `lint` works on plain lists.

**Upheld today.** By the body of `lint` happening to be a list comprehension
without a filter.

**Breaks it.**

```haskell
results =
  [ (name, fmap (analyze config) parseResult)
    | (name, parseResult@(Right _)) <- parsedFiles   -- "skip unparsable files"
  ]
-- compiles; `hadolint broken.Dockerfile` now crashes in NonEmpty.fromList
-- instead of reporting the parse error.
```

**Encoded.** `lint` is now polymorphic in the container
(`src/Hadolint/Lint.hs:60-69`):

```haskell
lint :: Traversable t => Configuration -> t (Text, Either Error Dockerfile) -> t (Format.Result Text DockerfileError)
```

A function of this type can only map over the structure, so it returns one
result per input in the same order; `lintIO` uses it at `NonEmpty` directly
and the second `NonEmpty.fromList` is gone. The evaluation strategy is the
same one as before (`parList` is `parTraversable` at lists).

```haskell
lint config parsedFiles =
  [ Format.toResult name (fmap (analyze config) parseResult)
    | (name, parseResult@(Right _)) <- parsedFiles ]
-- error: Couldn't match type ‘t’ with ‘[]’
```

---

## I7. An ignore pragma names at least one rule, and they are rule codes

**Invariant.** A successfully parsed `# hadolint ignore=…` pragma (also the
`stage` and `global` forms) carries one or more rule codes. The parser returns
`Maybe [Text]`: the list is never empty (it is built with `sepBy1`) and its
elements are rule codes, but neither fact is in the type.

**Where.**
- `src/Hadolint/Pragma.hs:53-60,80-89` — the parsers.
- `src/Hadolint/Pragma.hs:25-28,34-37,47-50` — the three folds each re-check
  `Just ignores@(_ : _)` and wrap every element with `RuleCode` by hand; the
  `_ -> acc` branch also swallows the impossible `Just []`.
- `src/Hadolint/Rule/DL1001.hs:16-19` — treats any `Just` as "has a pragma".

**Upheld today.** By `sepBy1` plus a defensive pattern at each use.

**Breaks it.**

```haskell
ruleList = Megaparsec.sepBy ruleName (spaces >> string "," >> spaces)  -- sepBy1 -> sepBy
-- compiles. "# hadolint ignore=" now parses to Just []: the three folds
-- drop it silently, but DL1001 (`Just _ -> False`) reports a pragma.
```

**Encoded.** The pragma parsers return
`Maybe IgnoredRules` with `type IgnoredRules = NonEmpty RuleCode`
(`src/Hadolint/Pragma.hs:56-69,90-102`). `ruleName` yields a `RuleCode` and
`ruleList` builds the `NonEmpty` as "one name, then `many (separator >> name)`"
— the definition of `sepBy1`, so the accepted language is the same. The three
folds match on `Just`/`Nothing` only; the defensive `(_ : _)` patterns and the
per-use `fmap RuleCode` are gone. (The character set of a rule name is still
only checked by the parser, see I15.)

```haskell
ruleList = Megaparsec.sepBy ruleName separator
-- error: Couldn't match type: [RuleCode] with: NonEmpty RuleCode
```

---

## I8. The three fields of a `ParsedShell` describe the same script

**Invariant.** In `ParsedShell {original, parsed, presentCommands}`, `parsed`
is the ShellCheck parse of `original` and `presentCommands` are the commands
found in `parsed`. Rules mix the three freely (e.g. DL3042 looks at both
`original` and `presentCommands`; `shellcheck` re-checks `original`).

**Where.**
- `src/Hadolint/Shell.hs:51-55` — the record, with an exported constructor and
  exported fields (the module has no export list).
- `src/Hadolint/Shell.hs:139-158` — `parseShell`, the only intended
  constructor.
- Readers: `Shell.hs:86-87,177-199`, `Rule/DL4006.hs:38`, `Rule/DL3042.hs:63`,
  every rule using `Shell.presentCommands`.

**Upheld today.** By nobody else building or updating one.

**Breaks it.**

```haskell
-- e.g. in a rule that wants to "normalise" the script first
normalise sh = sh {Shell.original = Text.toLower (Shell.original sh)}
-- compiles; ShellCheck now analyses a different script than the one the
-- DL rules extracted their commands from.
```

**Encoded.** `Hadolint.Shell` now has an export list
(`src/Hadolint/Shell.hs:1-56`) that exports the type `ParsedShell` without
its constructor. `original`, `parsed` and `presentCommands` are ordinary
functions rather than record fields (`Shell.hs:107-123`), so they can be
neither used to construct nor to update a value: `parseShell` is the only way
to obtain a `ParsedShell`. `DL4006` read the script through the constructor
and now uses `Shell.original`.

```haskell
normalise sh = sh {Shell.original = Text.toLower (Shell.original sh)}
-- error: Not in scope: record field ‘Shell.original’

fake sh = Shell.ParsedShell "echo hi" (Shell.parsed sh) []
-- error: Illegal term-level use of the type constructor ‘Shell.ParsedShell’
```

---

## I9. `getValueId` returns `maxBound` for "no value"

**Invariant.** `getValueId fId args` returns the id of the first argument
after the flag with id `fId`; when there is none it returns `maxBound :: Int`,
relying on no real token having that id.

**Where.**
- `src/Hadolint/Shell.hs:310-311` — `foldl min (maxBound :: Int)`.
- `src/Hadolint/Shell.hs:292-299` (`dropFlagArg`) and `304-308`
  (`getFlagArg`) put the result in a `Set Int` and test argument ids against
  it.

**Upheld today.** ShellCheck token ids are small, so the sentinel never
collides — but it is an ordinary `Int` that can be compared, added to, or
looked up.

**Breaks it.**

```haskell
-- "the value is the token right after the flag"
valueFollowsDirectly fId args = getValueId fId args - fId == 1
-- compiles; for a trailing flag this computes maxBound - fId and is merely
-- False by luck; `getValueId fId args + 1` would overflow to minBound.
```

**Encoded.** `getValueId :: Int -> [CmdPart] -> Maybe Int`
(`src/Hadolint/Shell.hs:380-383`); `dropFlagArg` and `getFlagArg` collect the
ids with `mapMaybe`. The sets they build contain the same real ids as before
(the sentinel never matched anything).

```haskell
valueFollowsDirectly fId args = getValueId fId args - fId == 1
-- error: Couldn't match expected type ‘Maybe Int’ with actual type ‘Int’
```

---

## I10. DL4001 tags curl as `0` and wget as `1`

**Invariant.** DL4001 remembers which download tools a stage used in an
`IntSet`, where `0` stands for curl and `1` for wget, and fires when the set
has two elements.

**Where.** `src/Hadolint/Rule/DL4001.hs:13,19-24,30-36`.

**Upheld today.** One `if w == "curl" then 0 else 1` and the knowledge that
only two tags exist.

**Breaks it.**

```haskell
extractCommands args =
  Set.fromList
    [ Text.length w                       -- any Int type-checks
      | w <- Shell.findCommandNames args,
        w == "curl" || w == "wget"
    ]
-- compiles, and by accident still "works" (both names have length 4 -> one
-- tag -> the rule never fires again).
```

**Encoded.** `data Downloader = Curl | Wget` and a
`Set Downloader` instead of the `IntSet` (`src/Hadolint/Rule/DL4001.hs:30-45`).

```haskell
extractCommands :: Shell.ParsedShell -> Set.Set Downloader
extractCommands args = Set.fromList [ Text.length w | … ]
-- error: Couldn't match expected type ‘Downloader’ with actual type ‘Int’
```

---

## I11. DL3059 reads `flags`/`count` only when the state is not `Empty`

**Invariant.** The state of DL3059 is `Acc {flags, count} | Empty`. `flags`
and `count` are partial record selectors; they may only be applied after
checking that the state is not `Empty`.

**Where.** `src/Hadolint/Rule/DL3059.hs:8-11,25-32`.

**Upheld today.** By the order of the guards: `state st == Empty` is tested
first, so the later guards that call `flags (state st)` and
`count (state st)` are not reached for `Empty`.

**Breaks it.**

```haskell
check line st (Run (RunArgs ar fl))
  | flags (state st) /= fl = ...          -- guards swapped
  | state st == Empty = ...
-- compiles (GHC only warns about partial fields with -Wpartial-fields,
-- which is not enabled); the first RUN of every Dockerfile crashes with
-- "No match in record selector flags".
```

**Encoded.** The state is `Maybe PreviousRun` with a
single-constructor record `PreviousRun {flags, count}`
(`src/Hadolint/Rule/DL3059.hs:8-34`), so the selectors are total and can only
be applied after matching on `Just`. The guard chain became one `case` with
the same decision table.

```haskell
check line st (Run (RunArgs ar fl))
  | flags (state st) /= fl = ...
-- error: Couldn't match type ‘Maybe PreviousRun’ with ‘PreviousRun’
```

---

## I12. A trusted registry string is a wildcard pattern

**Invariant.** An entry of `allowedRegistries` is not a registry name but a
pattern: `*` matches everything, `*suffix` and `prefix*` match by suffix /
prefix, anything else must be equal. The `Registry` newtype from
language-docker carries it as text and the shape is re-derived from the text
on every comparison.

**Where.** `src/Hadolint/Rule/DL3026.hs:41-60` — `isRegistryAllowed` and
`matchRegistry`; the order of the guards in `matchRegistry` defines the
syntax (`*x*` is a suffix pattern for `x*`).

**Upheld today.** By `matchRegistry` being the only function that looks at
the text.

**Breaks it.**

```haskell
isRegistryAllowed registry = registry `Set.member` Set.map unRegistry allowed
-- compiles and looks like a harmless simplification; `--trusted-registry
-- '*.example.com'` stops matching anything.
```

**Encoded.** Inside DL3026 the entries are parsed once into

```haskell
data RegistryPattern = AnyRegistry | RegistryEndingWith Text | RegistryStartingWith Text | ExactRegistry Text
```

by `parseRegistryPattern`, which has the guards of the old `matchRegistry` in
the same order, and `matchRegistry :: RegistryPattern -> Text -> Bool` is a
total match on the four shapes (`src/Hadolint/Rule/DL3026.hs:50-80`). The
configuration keeps its `Set Registry` (it is printed back verbatim by
`--verbose` and compared in the config specs), so the conversion happens where
the rule receives the set. The precedence quirk for `*x*` is preserved (see
suspected bug B4).

```haskell
isRegistryAllowed registry = registry `Set.member` Set.fromList patterns
-- error: Couldn't match type ‘RegistryPattern’ with ‘Text’
```

---

## I13. A `Command`'s `flags` are derived from its `arguments`

**Invariant.** `Command {name, arguments, flags}`: `flags` is
`getAllFlags arguments`, and the `partId` of a flag is the `partId` of the
argument it was read from. `getArgsNoFlags`, `dropFlagArg` and `getFlagArg`
join the two lists on `partId`.

**Where.** `src/Hadolint/Shell.hs:44-49` (type), `152-158` (built in
`parseShell`), `266-311` (the functions that join on `partId`).

**Upheld today.** By `parseShell`. `dropFlagArg` deliberately returns a
`Command` whose `flags` still mention flags whose value argument was removed.

**Breaks it.**

```haskell
cmd = Command "useradd" [CmdPart "-u" 1, CmdPart "12345" 2] [CmdPart "l" 7]
-- flag "l" points at token 7, which is not an argument of this command;
-- hasFlag "l" is True although the command line has no -l.
```

**Not encoded.** The natural encoding is an abstract `Command` with a
smart constructor that derives `flags`. But the existing unit tests
(`test/Hadolint/ShellSpec.hs:12-51`) build `Command`s with flags that do *not*
correspond to their arguments (e.g. flags `u` with ids 1 and 3 and no `-u`
arguments), and assert on the result. Making the constructor abstract would
mean rewriting what those tests construct, and `dropFlagArg` intentionally
returns a `Command` that only satisfies a weaker form of the invariant.

---

## I14. A `CmdPart` is either a raw word or a flag name

**Invariant.** `CmdPart {arg, partId}` is used for two different things: in
`arguments` `arg` is the word as written (`"--no-cache"`, `"-rf"`), in `flags`
it is one flag name without dashes (`"no-cache"`, `"r"`, `"f"`). Functions
that take a `Text` expect one or the other (`hasFlag "y"` vs `hasArg "-y"`).

**Where.** `src/Hadolint/Shell.hs:38-49`, `266-290`.

**Upheld today.** By the field (`arguments` / `flags`) the part is stored in.

**Breaks it.**

```haskell
hasYesOption = Shell.hasFlag "-y"     -- should be "y"; compiles, never True
getArgs' cmd = map Shell.arg (Shell.flags cmd)   -- flag names taken for words
```

**Not encoded.** Separate `Flag` and `Word` types would be right,
but `CmdPart` values of both kinds are written positionally in
`test/Hadolint/ShellSpec.hs`, and about forty rule modules pass flag names and
argument words as string literals to `hasFlag`, `hasAnyFlag`, `cmdHasArgs`,
`dropFlagArg` … . With `OverloadedStrings` a newtype with an `IsString`
instance would accept the same wrong literal, so the change would add noise
without making the mistake a compile error.

---

## I15. The prefix of a `RuleCode` says where the rule comes from

**Invariant.** A `RuleCode` is a `Text`. Codes starting with `DL` belong to
hadolint, `SC` followed by ShellCheck's numeric code belong to ShellCheck,
and `DL1000` is reserved for parse errors. The SARIF formatter derives the
source language of a finding from the prefix.

**Where.**
- `src/Hadolint/Rule.hs:74-84` — the newtype with an `IsString` instance.
- `src/Hadolint/Rule/Shellcheck.hs:198` — `"SC" ++ show code`.
- `src/Hadolint/Formatter/Sarif.hs:74-76` — `"DL" isPrefixOf` decides
  `dockerfile` vs `sh`.
- `src/Hadolint/Pragma.hs:86-89` — pragma codes are limited to the characters
  `DLSC0123456789`.
- `"DL1000"` literals in every formatter.

**Upheld today.** By string literals that follow the convention.

**Breaks it.**

```haskell
code = "D13008"            -- typo in a rule; compiles, can never be ignored
                           -- by a pragma and is reported as language "sh"
```

**Not encoded.** `data RuleCode = DL Int | SC Int` would reject
input that is accepted today: codes in `--ignore`, `--error` …, in the config
file and in environment variables are free text, an unknown one is silently
harmless, and `--verbose` prints them back exactly as given. Keeping that
behaviour needs a third "anything else" constructor, at which point the type
no longer rules anything out. The codes are also written as string literals
in every rule and in most tests.

---

## I16. A rule has one effective severity override

**Invariant.** The configuration keeps five separate lists (`errorRules`,
`warningRules`, `infoRules`, `styleRules`, `ignoreRules`). A rule that appears
in several of them gets exactly one effective level: ignore wins, then error,
warning, info, style.

**Where.**
- `src/Hadolint/Config/Configuration.hs:31-35,136-140`.
- `src/Hadolint/Lint.hs:69-87` — the precedence is the order of function
  composition in `correctSeverity`.

**Upheld today.** By the composition order in `fixSeverity`.

**Breaks it.**

```haskell
correctSeverity =
  makeSeverity DLStyleC styleRules      -- order reversed: style now wins
    . makeSeverity DLInfoC infoRules
    . makeSeverity DLWarningC warningRules
    . makeSeverity DLErrorC errorRules
```

**Not encoded.** A `Map RuleCode DLSeverity` would make "one level
per rule" structural, but the five lists are part of the observable
behaviour: `--verbose` prints each list, in input order and with duplicates,
and the config specs compare the individual fields (`partialErrorRules = …`).
The map could only be a derived view next to the lists, which does not remove
the possibility of composing them in the wrong order.

---

## I17. The checks in a `Result` are sorted by line

**Invariant.** Formatters print `checks` in the order they are stored and
expect that to be ascending line order.

**Where.** `src/Hadolint/Formatter/Format.hs:97-101` (`toResult` sorts),
`app/embedded.hs:56` (sorts again by hand).

**Upheld today.** By building results with `toResult`, or by remembering to
sort.

**Breaks it.**

```haskell
Format.Result file mempty (Hadolint.analyze def ast)   -- forgot the sort
```

**Encoded.** `newtype SortedFindings` in `src/Hadolint/Finding.hs:51-60`,
exported without its constructor; `sortByLine :: Findings -> SortedFindings`
is the only way to make one and `inLineOrder` reads it back. `Outcome`'s
`Linted` constructor holds a `SortedFindings`, so a result can not be built
from findings that were not sorted. `toResult` and `app/embedded.hs` both call
`sortByLine` (the same `Seq.unstableSort` as before, applied exactly once as
before), and the two test helpers that build a `Result` by hand now call it
too — their literal lists are already in ascending order with distinct lines,
so what they expect is unchanged.

```haskell
Format.Result file (Format.Linted (Hadolint.analyze def ast))   -- forgot the sort
-- error: Couldn't match type ‘Seq Finding’ with ‘SortedFindings’
```

---

## I18. Placeholder values stand for "no stage yet" / "no alias"

**Invariant.** Several rules use an ordinary value of the domain type as a
marker:

- `DL3033.hs:116,134,150,170` and `DL3041.hs:148,166,182,202` store the alias
  `""` in `stageAliases :: Map Int Text` for a stage without an alias, and
  later compare aliases with image names.
- `DL3066.hs:51,72` uses stage line `0` for "before the first `FROM`".
- `DL3009.hs:63,66,104-107` and `DL3060.hs:64,81-92` use a made-up
  `FROM scratch` base image for instructions before the first `FROM`, and
  later compare base images for equality.

**Upheld today.** By the placeholders not colliding with real values (line
numbers start at 1; an image is not normally called `""`).

**Breaks it.** No code change needed — a Dockerfile can collide with the
placeholder:

```dockerfile
RUN apt-get update
FROM scratch
```

The `RUN` on line 1 is attributed to the placeholder image, which is equal to
the real last stage `FROM scratch`, so DL3009 is reported for line 1 as if it
belonged to the final stage.

**Not encoded.** Replacing the placeholders by `Maybe` changes what
hadolint reports for the inputs where the placeholder collides with a real
value. In the example above, a `Maybe BaseImage` would no longer be equal to
the final `FROM scratch`, and the DL3009 finding on line 1 would disappear.
For the `""` alias of DL3033/DL3041 and the line `0` of DL3066 I could not
rule out an input that reaches the placeholder either (the parser accepts
`FROM ""`, for instance). Dropping the finding is arguably the correct
behaviour, but it is a behaviour change, so the collision is listed under
"Suspected bugs" (B5) instead.

---

## I19. A `simpleRule` check returns `True` for "instruction is fine"

**Invariant.** The predicate given to `simpleRule` returns `True` when the
instruction passes and `False` when the rule is violated; the helper
predicates in `Hadolint.Shell` have mixed polarity (`noCommands`,
`usingProgram`, `forgot…`).

**Where.** `src/Hadolint/Rule.hs:186-200`, and the `check` function of about
fifty rule modules.

**Upheld today.** By a comment on `simpleRule` and by tests for each rule.

**Breaks it.**

```haskell
check (Run (RunArgs args _)) = foldArguments (usingProgram "sudo") args  -- lost the `not`
```

**Not encoded.** A `data Verdict = Pass | Violation` instead of
`Bool` would be clearer, but it touches the `check` function of roughly fifty
rule modules, most of which are built from Boolean combinators (`&&`, `||`,
`all`, `not`, the `Shell.*` predicates). Each would need conversions at the
edges, which makes the rules harder to read and to write, and the polarity
mistake is exactly what each rule's `ruleCatches` / `ruleCatchesNot` tests
detect.

---

## I20. Configuration constructors are applied in field order

**Invariant.** `Configuration` and `PartialConfiguration` have 14 fields, of
which five consecutive ones are `[RuleCode]` and several are `Bool` /
`Maybe Bool`. They are built positionally in four places, which must all use
the same order.

**Where.** `src/Hadolint/Config/Configuration.hs:44-79,150-185`,
`Config/Commandline.hs:97-112`, `Config/Environment.hs:19-34`.

**Upheld today.** By careful reading.

**Breaks it.**

```haskell
    <*> getOverrideList "HADOLINT_OVERRIDE_WARNING"   -- these two lines swapped
    <*> getOverrideList "HADOLINT_OVERRIDE_ERROR"
```

**Not encoded.** Distinct newtypes per list (`ErrorRules`,
`WarningRules`, …) would make a swap a type error, but the fields are part of
the library API used by the tests as plain lists and `Maybe Bool`s
(`mempty {partialErrorRules = ["DL3010"]}`), and the `Semigroup` instance and
`applyPartialConfiguration` would only get longer. Using record syntax at the
four construction sites would address the risk better; that is not a type
change and so out of scope here.

---

## I21. ShellCheck rule state: `opts` equals `stageOpts ! stageIdx`

**Invariant.** In the state of the ShellCheck rule, `stageOpts` always has an
entry for the current `stageIdx`, and that entry equals `opts`.

**Where.** `src/Hadolint/Rule/Shellcheck.hs:14-22,55-190` — every function
that changes `opts` also runs `Map.update … stageIdx stageOpts`.

**Upheld today.** By each of the eight state transitions updating both.

**Breaks it.**

```haskell
setShell sh Acc {..} = Acc {opts = newOpts, defaultOpts, stageIdx, stageOpts, stages}
-- forgot the Map.update: a later `FROM thisstage` inherits the old shell.
```

**Not encoded.** Removing the redundancy (keeping only `stageOpts`
and deriving the current options from it) is a restructuring of the rule's
state machine: `Empty`, the first stage with index 0 and later stages behave
subtly differently today (`newStage` on `Empty` vs on `Acc`), and I could not
convince myself of an equivalent formulation with less state without risking
a change in which shell a stage inherits. Left as is.

---

## I22. `Int` keys are line numbers of a particular kind

**Invariant.** Several maps are keyed by `Int`s that are line numbers with a
specific meaning:

- `Process.hs:90-99` / `Pragma.hs:22-42`: `ignored` is keyed by the line an
  ignore pragma *applies to* (the pragma's own line + 1), `stageIgnored` by
  the line of a `FROM`.
- `DL3002.hs:9-15,47-49`: `IntMap` from the line of a stage's `FROM` to the
  line of its last root `USER` (`rememberLine` is even annotated with the
  wrong alias, `StageLine`).
- `DL3066.hs:11-16`: the same shape.

**Upheld today.** By type aliases (`StageLine`, `UserLine`, `Linenumber`),
all of which are `Int`.

**Breaks it.**

```haskell
rememberLine line (Acc from m) = Acc from (m |> Map.insert line from)  -- key and value swapped
```

**Not encoded.** `Linenumber` is a type alias exported by
language-docker and is what `InstructionPos` and `CheckFailure.line` carry;
newtypes for "line a pragma applies to" or "line of a `FROM`" would need
wrapping and unwrapping at every `IntMap` operation in three small modules,
for maps that never leave them. The off-by-one that does exist in this area
(B3) is a wrong comparison between two values of the *same* kind, which such
newtypes would not have caught.

---

## I23. Positional sets of stages in DL3049 / DL3057 keep their roles

**Invariant.** `DL3049.Acc` is `Acc StageID (Set StageID) (Set StageID)
(Set StageID)` — current stage, then the *good*, *silent* and *bad* stages, in
that order; `DL3057.Acc` is the same with *good* and *bad*. A stage is in at
most one of the sets.

**Where.** `src/Hadolint/Rule/DL3049.hs:20-23,48,53-77`,
`src/Hadolint/Rule/DL3057.hs:16-19,44,49-83`.

**Upheld today.** By matching the positions consistently.

**Breaks it.**

```haskell
markFailure (State fails (Acc _ b _ _)) = ...   -- binds the good set as `b`
```

**Not encoded.** The fix for positional confusion is a record with
named fields, which is not a new type in the sense of this exercise. Phantom
tags on the sets (`Set (Tagged Good StageID)`) would prevent mixing them up,
but every step of `markGood` / `markSilentByAlias` moves elements from one
set to another and would need a retagging. "A stage is in at most one set"
could be encoded as a `Map StageID Status`, but the rules are written as set
algebra (filter one set by alias, union, difference), and rewriting two
rules' state transitions for a state that never leaves its module carries
more risk of changing which lines are reported than the positional confusion
it prevents.

---

# Suspected bugs

Found while reading; **not fixed**. Each was reproduced with the hadolint
binary built from the baseline.

## B1. DL3000 crashes on a `WORKDIR` shorter than two characters

`src/Hadolint/Rule/DL3000.hs:22-25` — `isWindowsAbsolute` calls
`Text.index path 0` and `Text.index path 1` without checking the length.
(`DL3045.hs:86-91` has the same helper written safely.)

```dockerfile
FROM debian:11
WORKDIR a
```

```
hadolint: Data.Text.Internal.Fusion.Common.index: Index too large
```

Exit code 1, no findings printed. `WORKDIR ""` crashes the same way. A one
letter relative directory that is a letter triggers it; other single
characters only survive when the first one is not a letter (lazy `&&`).

## B2. Only one ShellCheck finding is reported per `RUN`

`src/Hadolint/Rule/Shellcheck.hs:48-52` collects the findings of one `RUN` in
a `Set CheckFailure`. `Ord CheckFailure` (`Rule.hs:95-96`) compares only the
line number, and all findings of one instruction share a line, so the set
keeps a single element.

```dockerfile
FROM debian:11
RUN echo $foo && cd bar
```

reports `SC2164` (cd without `|| exit`) but not `SC2086` (unquoted `$foo`),
although `RUN echo $foo` alone does report `SC2086`.

The same `Ord` instance is inconsistent with the derived `Eq`
(`compare a b == EQ` does not imply `a == b`).

## B3. A stage ignore pragma does not cover its own `FROM` line

`src/Hadolint/Process.hs:115-120` — `stageIgnores line` looks up the last key
of `stageIgnored` that is *strictly smaller* than the failure's line. The
keys are the lines of the `FROM` instructions, so a failure reported on a
`FROM` line is filtered with the pragma of the *previous* stage.

```dockerfile
FROM debian:11 AS a
RUN true
# hadolint stage ignore=DL3006,DL3007
FROM debian AS b
RUN true
# hadolint stage ignore=DL3006
FROM debian:latest
```

- Line 4 reports DL3006 although the pragma directly above it ignores DL3006.
- Line 7 does *not* report DL3007 (`latest`), although its own pragma only
  ignores DL3006: the pragma of stage `b` is applied instead.

## B4. `matchRegistry` treats `*x*` as a suffix pattern containing a star

`src/Hadolint/Rule/DL3026.hs:53-58` — a pattern with a star at both ends
(`*corp*`) takes the "starts with star" branch and requires the registry to
*end with* the literal text `corp*`, so it matches nothing. Probably intended
as "contains". (Kept as is by I12.)

## B5. The `"scratch"` placeholder collides with a real `FROM scratch`

See I18: in a Dockerfile whose first `RUN apt-get update` comes before any
`FROM` and whose last stage is literally `FROM scratch`, DL3009 (and DL3060
for yarn) attribute the early `RUN` to the last stage.
