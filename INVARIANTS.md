# Invariants that types could enforce

Scope: `src/` and `app/`. An entry is a property the code relies on but that
the type of the value does not express. Line numbers refer to the code as it
was before step 2 (the "Encoded" notes name the new locations).

Step 1 (find) lists the invariants. Step 2 (encode) adds a **Status** to each.

| ID | Invariant | Status |
|----|-----------|--------|
| I1 | Dockerfile list is non-empty | Encoded (`NonEmpty`, `Traversable`) |
| I2 | `"-"` means stdin | Encoded (`DockerfileSource`) |
| I3 | `"-"` means stdout | Encoded (`OutputDestination`) |
| I4 | Colour flag polarity | Encoded (`ColorMode`) |
| I5 | Line vs. stage ignore tables | Encoded (`LineIgnores`, `StageIgnores`) |
| I6 | DL4001 tool codes 0/1 | Encoded (`Downloader`) |
| I7 | `maxBound` as "no value" | Encoded (`Maybe Int`) |
| I8 | Raw arguments vs. flags | Encoded (`CmdFlag`) |
| I9 | `Result`: error xor sorted checks | Not encoded |
| I10 | Reported severity is never "ignore" | Not encoded |
| I11 | Positional configuration fields | Not encoded |
| I12 | Shape of rule codes | Not encoded |
| I13 | Last-wins severity merge | Not encoded |
| I14 | Stage index is a map key | Not encoded |
| I15 | Line 0 sentinel | Not encoded |
| I16 | Boolean rule state | Encoded (`HasHealthcheck`, `Position`) |
| I17 | Label names are `Text` | Not encoded |
| I18 | `getFilePath` only with `Just` | Not encoded |
| I19 | Ignore pragma names at least one rule | Encoded (`NonEmpty RuleCode`) |

Every "now a compile error" example below was checked against the new code
with GHC. Behaviour was checked by running the binaries built before and
after step 2 over 524 Dockerfiles (the literals of the rule tests plus
hand-written ones) in tty/json/stdin mode and over about 30 further
combinations of formats, output destinations, overrides, environment
variables and a config file: stdout, stderr and exit codes are identical.
The test suite (809 examples) passes. `app/embedded.hs` is only built for
wasm32 and could not be compiled here; none of the functions it uses changed
their type.

---

## I1 — The list of Dockerfiles to lint is non-empty

**Invariant.** `runLint` and `lintIO` are only ever given at least one
Dockerfile, and `lintIO` returns exactly one result per input.

**Where.** `app/Main.hs:48` (`NonEmpty.fromList $ dockerfiles cmd`),
`app/Main.hs:58-59` (the guard), `src/Hadolint/Lint.hs:33-34`
(`NonEmpty.toList` followed by `NonEmpty.fromList (lint ...)`),
`src/Hadolint/Config/Commandline.hs:45` (`dockerfiles :: [String]`).

**Upheld today.** By the order of the equations of `execute`: the
`dockerfiles = []` case is matched before `runLint` is reached. Inside
`lintIO` it holds because `lint` happens to be length-preserving.

**If broken.** Both `NonEmpty.fromList` calls are partial and crash at run time.

```haskell
-- app/Main.hs: compiles, crashes with "NonEmpty.fromList: empty list"
execute cmd config = runLint cmd config          -- the [] equation deleted
-- src/Hadolint/Lint.hs: compiles, crashes for every input
lintIO config dFiles = do
  parsedFiles <- mapM parseFile (NonEmpty.toList dFiles)
  return $ NonEmpty.fromList (lint config (filter isInteresting parsedFiles))
```

**Status: Encoded.** `runLint` (`app/Main.hs`) now takes a
`NonEmpty DockerfileSource`; `execute` obtains it with `NonEmpty.nonEmpty`,
so the "Please provide a Dockerfile" branch is the `Nothing` case rather than
an equation that has to come first. `Hadolint.Lint.lint` is generalised to
`Traversable t => Configuration -> t (..) -> t (..)` (same evaluation
strategy: `parList` *is* `parTraversable`), so `lintIO` maps over the
`NonEmpty` directly and both `NonEmpty.fromList` calls are gone.

```haskell
execute cmd config = runLint cmd (dockerfiles cmd) config
-- error: Couldn't match expected type: NonEmpty DockerfileSource
--                    with actual type: [DockerfileSource]
return $ lint config (filter isInteresting parsedFiles)
-- error: `filter` wants a list, `parsedFiles` is a NonEmpty; and a list
-- result does not match IO (NonEmpty (Result ..))
```

## I2 — The file name `"-"` means standard input

**Invariant.** A Dockerfile argument is either a path or the request to read
stdin; the request is represented by the path `"-"`.

**Where.** `src/Hadolint/Lint.hs:36-42` (`parseFile "-"`),
`src/Hadolint/Config/Commandline.hs:45,72`, `app/Main.hs:48`.

**Upheld today.** By one string literal pattern in a local function. Every
other holder of the value sees a `String`/`FilePath`.

**If broken.** Any code that treats the value as the path it claims to be
reads (or tries to read) a file called `-`, or forgets the stdin case.

```haskell
-- compiles; for `hadolint -` this checks for a file named "-" and never reads stdin
existing <- filterM doesFileExist (dockerfiles cmd)
-- compiles; stdin support is gone
parseFile s = do res <- Docker.parseFile s; return (Text.pack s, res)
```

**Status: Encoded.** New sum type in `src/Hadolint/Lint.hs`:
`data DockerfileSource = StandardInput | DockerfilePath FilePath`, with
`readDockerfileSource` (the one place where `"-"` is interpreted) and `dockerfileSourceName` (the name used in reports,
still `-` for stdin). `CommandlineConfig.dockerfiles` is
`[DockerfileSource]`, the command line parser reads with
`readDockerfileSource <$> str`, `lintIO` takes `NonEmpty DockerfileSource`
and pattern-matches on the constructors. Accepted input is unchanged.

```haskell
existing <- filterM doesFileExist (dockerfiles cmd)
-- error: Couldn't match type ‘[Char]’ with ‘DockerfileSource’
parseFile source = do res <- Docker.parseFile source; ...
-- error: Couldn't match type ‘DockerfileSource’ with ‘[Char]’
```

## I3 — The output destination `"-"` means standard output

**Invariant.** An output destination is either stdout or a file to
(over)write; stdout is represented by the path `"-"`, which is also the
default used to pad the list of destinations.

**Where.** `src/Hadolint/Formatter.hs:55-58` (`zipWithDef "-" TTY`,
`if p == "-"`), `src/Hadolint/Formatter.hs:61-68`,
`src/Hadolint/Config/Commandline.hs:47,87-95`, `app/Main.hs:50`.

**Upheld today.** By two occurrences of the same string literal that have to
agree.

**If broken.** A mismatch creates a file literally called `-` (or `""`).

```haskell
-- compiles; `hadolint Dockerfile` now tries to open the file "" for writing
ziplist = zipWithDef "" TTY paths formats
-- compiles; `-o -` truncates and writes a file named "-"
writePath (p, f) = withFile p WriteMode (\h -> hWrite h f nocolor filePathInReport allResults)
```

**Status: Encoded.** New sum type in
`src/Hadolint/Formatter/Format.hs`:
`data OutputDestination = StandardOutput | OutputFile FilePath`, with
`readOutputDestination` (the one place where `"-"` is interpreted). There
is deliberately no `IsString` instance for either type, so a string literal
cannot stand in for a destination or a source.
`CommandlineConfig.output` is `[OutputDestination]`,
`Hadolint.Formatter.write` takes `[OutputDestination]`, pads with
`StandardOutput` and matches on the constructor instead of comparing strings.

```haskell
ziplist = zipWithDef "" TTY destinations formats
-- error: Couldn't match type ‘[Char]’ with ‘OutputDestination’
writeTo (p, f) = withFile p WriteMode (\h -> ...)
-- error: Couldn't match type ‘OutputDestination’ with ‘[Char]’
writeTo (p, f) = if p == ("-" :: FilePath) then ... else ...
-- error: Couldn't match type ‘[Char]’ with ‘OutputDestination’
```

Test code adapted (no expectation changed): the expected values in
`test/Hadolint/Config/CommandlineSpec.hs` wrap the file names in
`DockerfilePath` / `OutputFile` (this also covers I2).

## I4 — The colour flag has negative polarity (`True` = no colour)

**Invariant.** The `Bool` handed from the configuration to the formatters
means "do **not** colourise".

**Where.** `app/Main.hs:52` (`noColor conf`), `src/Hadolint/Formatter.hs:27,31,42,48,52`
(`nocolor`), `src/Hadolint/Formatter/TTY.hs:22-30` (`formatCheck nocolor`),
`src/Hadolint/Formatter/TTY.hs:37-47` (`hWrite handle results color` — the
parameter is called `color` but receives `nocolor`).

**Upheld today.** By parameter naming, which is already inconsistent: the
parameter of `TTY.hWrite` is named for the opposite meaning.

**If broken.** Colours are inverted; everything type-checks because every
`Bool` is as good as another.

```haskell
-- compiles; someone "fixes" TTY.hWrite according to its parameter name
writeChecks fileName = mapM_ (hPutStrLn handle . Text.unpack . formatCheck (not color) fileName)
-- compiles; passes an unrelated flag
write destinations (formats conf) (verbose conf) filePathInReport res
```

**Status: Encoded.** New type in `src/Hadolint/Formatter/Format.hs`:
`data ColorMode = Color | NoColor`, and `colorModeFromNoColor :: Bool ->
ColorMode`, which is the only place that knows the polarity of the
`no-color` setting. `Formatter.write`, `Formatter.hWrite`, `TTY.hWrite` and
`TTY.formatCheck` take a `ColorMode`; `app/Main.hs` converts once.
`Configuration.noColor` stays a `Bool`: it mirrors the `no-color` key of the
config file / CLI / `NO_COLOR`, and changing it would ripple through every
configuration test without making that record safer (see I11).

Test code adapted (no expectation changed): `test/Helpers.hs` passes
`colorModeFromNoColor ?noColor` to `write` and `NoColor` instead of `True`
to `formatCheck`; `test/Hadolint/Formatter/SonarQubeSpec.hs` likewise.

```haskell
formatCheck (not colorMode) fileName
-- error: Couldn't match expected type ‘Bool’ with actual type ‘ColorMode’
write destinations (formats conf) (verbose conf) filePathInReport res
-- error: Couldn't match expected type ‘ColorMode’ with actual type ‘Bool’
```

## I5 — Per-line and per-stage ignore tables are different things with the same type

**Invariant.** `Pragma.ignored` maps *the line an inline pragma applies to*
to rule codes and is looked up by exact line. `Pragma.stageIgnored` maps *the
first line of a stage* to rule codes and is looked up by "greatest key below
the line". Both are `IntMap (Set RuleCode)`; each must only be queried with
its own lookup.

**Where.** `src/Hadolint/Pragma.hs:22-29` and `:31-42`,
`src/Hadolint/Process.hs:88-97` (`AnalisisResult`), `:109-120` (the two
lookups), `:130-131` (positional applicative construction).

**Upheld today.** By field names and by the order of two applicative
arguments.

**If broken.** Inline pragmas silently start to cover the rest of the stage,
and stage pragmas only cover one line.

```haskell
-- compiles; the two tables are swapped
AnalisisResult <$> Hadolint.Pragma.stageIgnored <*> Hadolint.Pragma.ignored <*> ...
-- compiles; exact lookup in the per-stage table
stageIgnores line = fromMaybe Set.empty (SMap.lookup line stageIgnored)
```

**Status: Encoded.** Two abstract newtypes in
`src/Hadolint/Pragma.hs`, `LineIgnores` and `StageIgnores` (constructors not
exported), each with its own and only query: `ignoredOnLine :: Linenumber ->
LineIgnores -> Set RuleCode` and `ignoredInStageOf :: Linenumber ->
StageIgnores -> Set RuleCode`. The folds `ignored` / `stageIgnored` produce
them; `Process.AnalisisResult` stores them; the lookup code moved verbatim
from `Process.run` into the two functions.

```haskell
AnalisisResult <$> Hadolint.Pragma.stageIgnored <*> Hadolint.Pragma.ignored <*> ...
-- error: Couldn't match type ‘StageIgnores’ with ‘LineIgnores’
stageIgnores line = Hadolint.Pragma.ignoredOnLine line stageIgnored
-- error: Couldn't match type ‘LineIgnores’ with ‘StageIgnores’
stageIgnores line = fromMaybe Set.empty (SMap.lookup line stageIgnored)
-- error: Couldn't match type ‘IntMap (Set RuleCode)’ with ‘StageIgnores’
```

## I6 — DL4001 encodes "curl" and "wget" as the integers 0 and 1

**Invariant.** The rule state is an `IntSet` whose only legal members are `0`
(curl was used) and `1` (wget was used); "both used" is `size >= 2`.

**Where.** `src/Hadolint/Rule/DL4001.hs:13,22,30-36`.

**Upheld today.** By the `if w == "curl" then 0 else 1` expression and the
filter next to it.

**If broken.** A third number makes `size >= 2` true without both tools.

```haskell
-- compiles; "curl" twice now counts as two different tools
extractCommands args = Set.fromList (zipWith const [0 ..] (filter isDownloader (Shell.findCommandNames args)))
```

**Status: Encoded.** `data Downloader = Curl | Wget` in
`src/Hadolint/Rule/DL4001.hs`; the state is a `Set Downloader` (at most two
members by construction) and command names are classified by
`downloader :: Text -> Maybe Downloader`.

```haskell
extractCommands args = Set.fromList (zipWith const [0 ..] (mapMaybe downloader (Shell.findCommandNames args)))
-- error: No instance for ‘Enum Downloader’ / ‘Num Downloader’
```

## I7 — `Shell.getValueId` returns `maxBound` for "this flag has no value"

**Invariant.** The id of the argument following a flag is an `Int`; when
there is no following argument the function returns the sentinel
`maxBound :: Int`, which callers must never treat as a real token id.

**Where.** `src/Hadolint/Shell.hs:310-311` (definition), `:295-299`
(`dropFlagArg`), `:305-308` (`getFlagArg`).

**Upheld today.** By the fact that ShellCheck never hands out the id
`maxBound`, so the sentinel never matches anything in a `Set.member` test.

**If broken.** Arithmetic or comparison on the sentinel gives nonsense.

```haskell
-- compiles; "the value directly follows the flag" overflows for a trailing flag
valueIsAdjacent fId args = getValueId fId args == fId + 1 || getValueId fId args + 1 > fId
```

**Status: Encoded.** `Shell.getValueId :: Int -> [CmdPart] -> Maybe
Int`; `dropFlagArg` and `getFlagArg` only collect the `Just` ids.
(The only theoretical difference: a token whose id *is* `maxBound` used to be
matched by the sentinel. ShellCheck numbers tokens from a small counter, so
no input can produce it.)

```haskell
valueIsAdjacent fId args = getValueId fId args == fId + 1
-- error: Couldn't match expected type ‘Maybe Int’ with actual type ‘Int’
```

## I8 — `Command.arguments` and `Command.flags` hold different kinds of text

**Invariant.** `arguments` holds every word after the command name verbatim
(`"-rf"`, `"--name=x"`); `flags` holds normalised flag names without dashes,
one per short flag (`"r"`, `"f"`, `"name"`), each carrying the token id of
the argument it came from. Both are `[CmdPart]`.

**Where.** `src/Hadolint/Shell.hs:38-49`, `:156` (construction), `:266-273`
(`getAllFlags`), `:275-311` (consumers).

**Upheld today.** By the single construction site in `parseShell` and by
field names.

**If broken.** Flag queries are made against raw arguments or vice versa and
quietly never match.

```haskell
-- compiles; fields swapped
Just n -> Just $ Command (Text.pack n) (getAllFlags allArgs) allArgs
-- compiles; looks for the flag name among raw arguments, never true for "-o"
hasFlag flag Command {arguments} = any ((== flag) . arg) arguments
```

**Status: Encoded.** New type `Shell.CmdFlag { flagName, flagPartId }`;
`Command.flags :: [CmdFlag]`, `getAllFlags :: [CmdPart] -> [CmdFlag]`.
`CmdPart` remains the type of the verbatim words.

Test code adapted (constructor rename only): the flag lists in
`test/Hadolint/ShellSpec.hs` are written with `CmdFlag` instead of `CmdPart`.

```haskell
Just n -> Just $ Command (Text.pack n) (getAllFlags allArgs) allArgs
-- error: Couldn't match type ‘CmdFlag’ with ‘CmdPart’
hasFlag flag Command {arguments} = any ((== flag) . flagName) arguments
-- error: Couldn't match type ‘CmdPart’ with ‘CmdFlag’
```

## I9 — A `Result` holds either one parse error or the sorted checks, never both

**Invariant.** `errors` is empty or a singleton; if it is non-empty `checks`
is empty; `checks` is sorted by line.

**Where.** `src/Hadolint/Formatter/Format.hs:91-101` (`Result`, `toResult`),
`app/Main.hs:25-29` (`noFailure` enumerates the shapes),
`app/embedded.hs:49-56` (builds a `Result` by hand and repeats the sort).

**Upheld today.** By `toResult`, by convention at the second construction
site in `embedded.hs`.

**If broken.** Output order is no longer by line, or a file is reported both
as unparsable and with findings.

```haskell
-- compiles; unsorted checks and an error at the same time
Format.Result file (Seq.singleton err) (Hadolint.analyze def ast)
```

**Status: Not encoded.** The natural encoding is a sum
(`ParseFailed name err | Linted name sortedChecks`) behind `toResult`.
Three things speak against it here: (1) the formatter tests
(`test/Helpers.hs`, `SonarQubeSpec.hs`) build `Result` values directly from
check lists in whatever order the test wrote them, and their expected output
depends on that order, so a sorted-by-construction type cannot be introduced
without changing what tests feed in; (2) `app/embedded.hs` also builds
`Result` by hand and is only compiled for wasm32, so I could not type-check a
change to it; (3) all nine formatters treat `errors` and `checks` uniformly
as two sequences, so the sum type would make each of them longer, not
simpler.

## I10 — A reported failure never has severity `DLIgnoreC`

**Invariant.** `DLIgnoreC` is legal as a rule's *default* severity (the rule
is off unless overridden) and as a *failure threshold*, but after
`Lint.fixSeverity` no `CheckFailure` carries it. The formatters rely on that.

**Where.** `src/Hadolint/Rule.hs:20-26`, `src/Hadolint/Lint.hs:65-87`
(the filter), `src/Hadolint/Rule/DL1001.hs:13`, `src/Hadolint/Rule/DL3057.hs:25`,
`src/Hadolint/Formatter/Format.hs:103-110` (`_ -> ""`),
`src/Hadolint/Formatter/Codeclimate.hs:104-111`, `Sarif.hs:160-163`,
`SonarQube.hs:98-106`, `TTY.hs:49-56`.

**Upheld today.** By the `severity /= DLIgnoreC` filter in `fixSeverity`.
`Hadolint.Process.run` (public) returns failures *before* that filter.

**If broken.** Formatters print an empty severity, e.g. `file:3 DL3057 : ...`.

```haskell
-- compiles; formats the unfiltered failures
res = Format.toResult name (Right (Hadolint.Process.run config dockerfile))
```

**Status: Not encoded.** It needs two severity types (one with and
one without "ignore") and therefore two failure types, with the conversion
in `fixSeverity`. `CheckFailure`/`DLSeverity` are used by all ~70 rule
modules, all formatters, the public `Hadolint` API and most of the test
suite (which builds `CheckFailure` values with `DLSeverity` and passes them
straight to formatters). The split would be a large mechanical change for an
invariant that has a single enforcement point; I judged that it makes the
code harder to change rather than safer.

## I11 — Configuration records are built positionally from many fields of the same type

**Invariant.** `PartialConfiguration`/`Configuration` have 14 fields, among
them five adjacent `[RuleCode]` (error, warning, info, style, ignore) and
five `Maybe Bool`/`Bool`. Each producer must list them in declaration order.

**Where.** `src/Hadolint/Config/Configuration.hs:25-41,44-60,62-79,130-185`,
`src/Hadolint/Config/Environment.hs:20-34`,
`src/Hadolint/Config/Commandline.hs:97-112`.

**Upheld today.** By careful ordering at five positional construction sites.

**If broken.** e.g. `--error` rules become warnings.

```haskell
-- compiles; error and warning overrides swapped
<*> getOverrideList "HADOLINT_OVERRIDE_WARNING"
<*> getOverrideList "HADOLINT_OVERRIDE_ERROR"
```

**Status: Not encoded.** The danger is positional construction;
the remedy is record syntax at the construction sites, which is not a type
change (out of scope). Type-level remedies — a newtype per field
(`ErrorRules`, `WarningRules`, …) or a single `Map RuleCode DLSeverity` —
would change `Eq`/`Show` and the field types that
`ConfigurationSpec`/`ConfigfileSpec`/`EnvironmentSpec`/`CommandlineSpec`
assert on (dozens of `mempty { partialErrorRules = [...] }` expectations),
and the `Map` variant would also have to reproduce today's precedence
(`error` beats `warning` beats `info` beats `style` when a code is listed
twice) to keep behaviour. Not worth it.

## I12 — Rule codes have a shape (`DL<digits>` / `SC<digits>`)

**Invariant.** Sarif decides the source language by the `"DL"` prefix;
pragmas only accept the characters `DLSC0123456789`; ShellCheck codes are
built as `"SC" ++ show n`. `RuleCode` itself wraps any `Text` and has an
`IsString` instance.

**Where.** `src/Hadolint/Rule.hs:74-84`, `src/Hadolint/Pragma.hs:86-89`,
`src/Hadolint/Rule/Shellcheck.hs:198`, `src/Hadolint/Formatter/Sarif.hs:74-76`,
every `code = "DLxxxx"` in `src/Hadolint/Rule/*.hs`.

**Upheld today.** By the literals in the rule modules.

**If broken.** A typo'd code can never be ignored or overridden.

```haskell
code = "DL 3001"      -- compiles; no pragma can name it, config can
code = "dl3001"       -- compiles; Sarif reports the language "sh"
```

**Status: Not encoded.** Configuration and environment accept any
text as a rule code today (an unknown code is simply never matched), so a
validating smart constructor would either reject input that is accepted now
or need an "anything else" case that defeats it. A structured
`DL Int | SC Int` representation would also lose leading zeros and thus not
round-trip the text that is printed. The `IsString` instance is what the
whole test suite and every rule module use to write codes.

## I13 — "Last one wins" merging of severities relies on an unlawful `Monoid`

**Invariant.** `PartialConfiguration`'s `(<>)` must let the right-hand
failure threshold win when both sides set one and keep the left one
otherwise. It gets that from `Maybe DLSeverity`'s `Semigroup`, i.e. from
`instance Semigroup DLSeverity where _ <> s2 = s2`, whose `Monoid` instance
(`mempty = DLIgnoreC`) violates the right identity law.

**Where.** `src/Hadolint/Rule.hs:59-61`,
`src/Hadolint/Config/Configuration.hs:167,185`.

**Upheld today.** By only ever using `<>` through `Maybe`.

**If broken.**

```haskell
-- compiles; yields DLIgnoreC (never fail) instead of the configured threshold
threshold = mconcat [fromCli, fromFile] <> mempty :: DLSeverity
```

**Status: Not encoded.** The fitting type is
`Maybe (Data.Semigroup.Last DLSeverity)` for the threshold field, which
changes the type that the configuration tests compare against
(`partialFailureThreshold = Just DLErrorC`), and the unlawful instance itself
could only be removed, which is out of scope ("removing an instance").

## I14 — The current stage index is always a key of the per-stage map

**Invariant.** In the stage-tracking accumulators, `stageIdx` is a key of
`envs` / `stageOpts`, and (in ShellCheck's) `opts == stageOpts ! stageIdx`.

**Where.** `src/Hadolint/Rule/DL3033.hs:14-17,119-126`,
`src/Hadolint/Rule/DL3041.hs:14-18,151-158`,
`src/Hadolint/Rule/Shellcheck.hs:14-22,118-190`.

**Upheld today.** Every constructor call inserts the key it makes current;
updates use `Map.adjust`/`Map.update`, which silently do nothing otherwise.

**If broken.** `ENV` declarations of the stage are dropped without an error.

```haskell
-- compiles; the new stage has no entry, so later `Map.adjust` calls are no-ops
newStage _ (Acc stageIdx stageAliases envs args) = Acc (stageIdx + 1) stageAliases envs args
```

**Status: Not encoded.** The encoding would restructure the three
accumulators into "current stage data + finished stages" (a zipper-like
record), i.e. rewrite the stage-tracking logic of DL3033, DL3041 and the
ShellCheck rule. These are the most intricate folds in the code base and
their exact behaviour for odd inputs (instructions before the first `FROM`,
stage index 0 vs 1) is observable; the risk of changing results outweighs
the benefit.

## I15 — Line number 0 stands for "before the first `FROM`"

**Invariant.** `Linenumber` is a plain `Int`; real lines are `>= 1` and `0`
is used as the key of the implicit stage that precedes any `FROM`.

**Where.** `src/Hadolint/Rule/DL3066.hs:51,72`,
`src/Hadolint/Process.hs:115-120` (`0 : [...]`).

**Upheld today.** By the parser never producing line 0.

**If broken.** A failure reported at line 0, or a wrong stage lookup.

```haskell
rememberLine line Empty = Acc 0 (Map.singleton 0 0) Set.empty   -- compiles; failure on line 0
```

**Status: Not encoded.** `Linenumber` is a type alias exported by
`language-docker` and appears in every rule signature and in
`CheckFailure`; wrapping it locally would need conversions at every
`InstructionPos` boundary.

## I16 — Boolean rule state

**Invariant.** DL3012's state `Bool` means "a HEALTHCHECK was already seen in
this stage"; DL3061's means "a FROM was already seen".

**Where.** `src/Hadolint/Rule/DL3012.hs:8-16`, `src/Hadolint/Rule/DL3061.hs:8-21`.

**Upheld today.** By reading the ten lines around it.

**If broken.**

```haskell
check _ st From {} = st |> replaceWith True   -- compiles in DL3012; every first HEALTHCHECK fails
```

**Status: Encoded.** Following the precedent of `HasCmd`/`NoCmd`
in DL4003: `data HasHealthcheck = HasHealthcheck | NoHealthcheck` in
`src/Hadolint/Rule/DL3012.hs` and
`data Position = BeforeFirstFrom | AfterFirstFrom` in
`src/Hadolint/Rule/DL3061.hs`; the guards became `case` expressions.

```haskell
check _ st From {} = st |> replaceWith True
-- error: Couldn't match expected type ‘HasHealthcheck’ with actual type ‘Bool’
```

## I17 — Label names are `Text`

**Invariant.** `LabelName` is a type alias, so a label name, a label value
and a label-type keyword are interchangeable.

**Where.** `src/Hadolint/Rule.hs:109,151`,
`src/Hadolint/Config/Environment.hs:103-114`,
`src/Hadolint/Config/Commandline.hs:278-287`, `src/Hadolint/Rule/DL3049.hs`-`DL3058.hs`.

**Upheld today.** By the order of tuple components.

**If broken.**

```haskell
convertToLabelSchema (tln, tlt) = ... Right lt -> Right (tlt, lt)   -- compiles; name and type text swapped
```

**Status: Not encoded.** Label names from the schema are compared
with label keys that come out of `language-docker` as plain `Text` pairs, so
a newtype would be unwrapped at almost every use; it is part of the public
API (`Hadolint.LabelName`, `LabelSchema`) and of the configuration tests.
Low benefit.

## I18 — `getFilePath` is only called with `Just`

**Invariant.** The formatters test `null filePathInReport` and only then call
`getFilePath`, whose `Nothing` case returns `""`.

**Where.** `src/Hadolint/Formatter/Checkstyle.hs:77,104-106`,
`Codeclimate.hs:102,153-155`, `SonarQube.hs:84,108-110`, `JUnit.hs:97`.

**Upheld today.** By the `if null ...` in front of each call.

**If broken.**

```haskell
filepath = getFilePath filePathInReport   -- compiles; empty file name in the report
```

**Status: Not encoded.** The fix is to replace the test-then-call
pair by `maybe filename Text.pack filePathInReport`, a total-function
rewrite without a new type (out of scope).

## I19 — An ignore pragma names at least one rule

**Invariant.** A successfully parsed `ignore=` pragma carries a non-empty
list of rule codes, and each of them is meant as a `RuleCode`.

**Where.** `src/Hadolint/Pragma.hs:22-51` (`Just ignores@(_ : _)` three
times, `fmap RuleCode` three times), `:53-89` (the parsers, `sepBy1`).

**Upheld today.** By `sepBy1` in `ruleList`; the consumers re-check with a
pattern and have a dead fallback branch.

**If broken.**

```haskell
ruleList = Megaparsec.sepBy ruleName (spaces >> string "," >> spaces)
-- compiles; `# hadolint ignore=` now parses, and is silently dropped by the `_ -> acc` branch
```

**Status: Encoded.** The pragma parsers (`ignoreParser`,
`stageIgnoreParser`, `globalIgnoreParser`, `ignore`, `ruleList` in
`src/Hadolint/Pragma.hs`) now return `NonEmpty RuleCode`: `ruleList` builds
the `:|` itself (same grammar as `sepBy1`), and the conversion to `RuleCode`
happens once, in the parser, instead of at three use sites. The three folds
match `Just ignores` / `Nothing`; the re-check and the dead branch are gone.
The exported, tested `parseIgnorePragma :: Text -> Maybe [Text]` keeps its
type.

```haskell
ruleList = Megaparsec.sepBy ruleCode separator
-- error: Couldn't match type: [RuleCode] with: NonEmpty RuleCode
```

---

# Suspected bugs

Not fixed, as instructed. All reproduced with the binary built from the
unmodified sources; the binary built after step 2 behaves identically.

### B1 — `WORKDIR` with a one-character relative path crashes hadolint

`src/Hadolint/Rule/DL3000.hs:22-25`: `isWindowsAbsolute` evaluates
`Text.index path 1` without checking the length.

```dockerfile
FROM debian:11
WORKDIR a
```

```
hadolint: Data.Text.Internal.Fusion.Common.index: Index too large
```

Exit code 1 and no findings at all, for this and for every other file given
in the same invocation. (An empty path after quote stripping, `WORKDIR ""`,
would hit `Text.index path 0` in the same way.)

### B2 — Only one ShellCheck finding is reported per `RUN` instruction

`src/Hadolint/Rule.hs:95-96` defines `Ord CheckFailure` by line number only,
and `src/Hadolint/Rule/Shellcheck.hs:48-52` collects the findings of one
`RUN` in a `Set CheckFailure`. All of them have the same line, so they
compare equal and the set keeps a single one.

```dockerfile
FROM debian:11
RUN echo $foo; cd /tmp; echo `ls`
```

Reports only `SC2006` for line 2. With `RUN echo $foo` alone, `SC2086` is
reported, so it is lost in the combined case.

The same `Ord` instance is inconsistent with the derived `Eq`, and it is what
`Format.toResult` sorts with (`Seq.unstableSort`), so the relative order of
findings on the same line is whatever the sort leaves.

### B3 — A stage ignore pragma does not cover the `FROM` line of its stage

`src/Hadolint/Process.hs:114-120` (now `Pragma.ignoredInStageOf`) looks for
the last stage key *strictly below* the failure's line, but the pragma is
stored under the line of the `FROM` itself.

```dockerfile
FROM debian:11 AS a
# hadolint stage ignore=DL3006
FROM debian AS b
RUN true
```

Still reports `3 DL3006 warning: Always tag the version of an image
explicitly`. A finding on line 3 is looked up in the stage that starts on
line 1.

### B4 — `Monoid DLSeverity` is not a monoid

`src/Hadolint/Rule.hs:59-61`: with `_ <> s2 = s2` and `mempty = DLIgnoreC`,
`s <> mempty == DLIgnoreC /= s`. Not observable through the CLI today,
because the instance is only used through `Maybe` (see I13).

### B5 — Naming: `TTY.hWrite`'s colour parameter meant the opposite

Before step 2 the third parameter of `Hadolint.Formatter.TTY.hWrite` was
called `color` but received (and forwarded as) the `nocolor` flag. Behaviour
was correct; only the name was wrong. It disappeared with I4.
