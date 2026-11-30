module Hadolint.Rule where

import Data.Default
import Data.String (IsString (..))
import Data.Text (Text, unpack)
import GHC.Generics (Generic)
import Language.Docker.Syntax
import Prettyprinter (Pretty, pretty)
import qualified Control.Foldl as Foldl
import qualified Data.Map as Map
import qualified Data.Sequence as Seq
import qualified Data.Text as Text
import qualified Data.YAML as Yaml

infixl 0 |>

(|>) :: a -> (a -> b) -> b
x |> f = f x

-- | Severity of a rule violation.
--
-- The ordering is given by 'severityRank', not by the order in which the
-- constructors are declared: @DLErrorC@ is the most severe and compares
-- smallest. @--failure-threshold@ relies on this (@severity <= cutoff@).
data DLSeverity
  = DLErrorC
  | DLWarningC
  | DLInfoC
  | DLStyleC
  | DLIgnoreC
  deriving (Eq, Show, Generic, Enum, Bounded)

-- | Rank of a severity: the lower, the more severe.
severityRank :: DLSeverity -> Int
severityRank DLErrorC = 0
severityRank DLWarningC = 1
severityRank DLInfoC = 2
severityRank DLStyleC = 3
severityRank DLIgnoreC = 4

instance Ord DLSeverity where
  compare a b = compare (severityRank a) (severityRank b)

-- | The canonical name of a severity, as accepted in configuration and on
-- the command line and as shown by @--verbose@.
severityName :: DLSeverity -> Text
severityName DLErrorC = "error"
severityName DLWarningC = "warning"
severityName DLInfoC = "info"
severityName DLStyleC = "style"
severityName DLIgnoreC = "ignore"

instance Yaml.FromYAML DLSeverity where
  parseYAML = withSeverity pure

withSeverity ::
  (DLSeverity -> Yaml.Parser a) ->
  Yaml.Node Yaml.Pos ->
  Yaml.Parser a
withSeverity f v@(Yaml.Scalar _ (Yaml.SStr b)) =
  case readEitherSeverity b of
    Right s -> f s
    Left _ -> Yaml.typeMismatch "severity" v
withSeverity _ v = Yaml.typeMismatch "severity" v

readEitherSeverity :: Text -> Either String DLSeverity
readEitherSeverity t =
  maybe (Left ("Invalid severity: " ++ unpack t)) Right (readMaybeSeverity t)

-- | Parses every 'severityName', plus @none@ as an alias of @ignore@.
readMaybeSeverity :: Text -> Maybe DLSeverity
readMaybeSeverity t = lookup t severityNames
  where
    severityNames =
      [(severityName s, s) | s <- [minBound .. maxBound]] <> [("none", DLIgnoreC)]

instance Semigroup DLSeverity where _ <> s2 = s2

instance Monoid DLSeverity where mempty = DLIgnoreC

instance Default DLSeverity where
  def = DLInfoC

instance Pretty DLSeverity where
  pretty = pretty . severityName


newtype RuleCode = RuleCode {unRuleCode :: Text}
  deriving (Eq, Ord)

instance Show RuleCode where
  show rc = show (unRuleCode rc)

instance IsString RuleCode where
  fromString = RuleCode . Text.pack

instance Pretty RuleCode where
  pretty rc = pretty $ show rc


data CheckFailure = CheckFailure
  { code :: RuleCode,
    severity :: DLSeverity,
    message :: Text.Text,
    line :: Linenumber
  }
  deriving (Show, Eq)

-- There is deliberately no @Ord CheckFailure@ instance. Ordering failures
-- by line alone is not consistent with 'Eq', so such an instance would make
-- @Set CheckFailure@ and @Map CheckFailure@ silently merge distinct failures
-- that share a line. Use 'compareByLine' or 'sortByLine' explicitly.

-- | Compares failures by line number only.
compareByLine :: CheckFailure -> CheckFailure -> Ordering
compareByLine a b = compare (line a) (line b)

-- | Sorts failures by line number. The relative order of failures on the
-- same line is unspecified (this is an unstable sort).
sortByLine :: Seq.Seq CheckFailure -> Seq.Seq CheckFailure
sortByLine = Seq.unstableSortBy compareByLine


type Failures = Seq.Seq CheckFailure


data State a = State
  { failures :: Failures,
    state :: a
  }
  deriving (Show)


type LabelName = Text.Text

data LabelType
  = Email
  | GitHash
  | RawText
  | Rfc3339
  | SemVer
  | Spdx
  | Url
  deriving (Eq, Show, Enum, Bounded)

-- | The canonical name of a label type, as accepted in configuration and on
-- the command line and as shown by @--verbose@.
labelTypeName :: LabelType -> Text
labelTypeName Email = "email"
labelTypeName GitHash = "hash"
labelTypeName RawText = "text"
labelTypeName Rfc3339 = "rfc3339"
labelTypeName SemVer = "semver"
labelTypeName Spdx = "spdx"
labelTypeName Url = "url"

-- | Parses every 'labelTypeName', plus the empty text as 'RawText'.
readEitherLabelType :: Text -> Either Text LabelType
readEitherLabelType t =
  maybe (Left ("invalid label type: " <> t)) Right (lookup t labelTypeNames)
  where
    labelTypeNames =
      [(labelTypeName lt, lt) | lt <- [minBound .. maxBound]] <> [("", RawText)]

instance Yaml.FromYAML LabelType where
  parseYAML = withLabelType pure

withLabelType :: (LabelType -> Yaml.Parser a) -> Yaml.Node Yaml.Pos -> Yaml.Parser a
withLabelType f v@(Yaml.Scalar _ (Yaml.SStr b)) =
    case readEitherLabelType b of
      Right lt -> f lt
      Left _ -> Yaml.typeMismatch "labeltype" v
withLabelType _ v = Yaml.typeMismatch "labeltype" v

instance Pretty LabelType where
  pretty = pretty . labelTypeName

type LabelSchema = Map.Map LabelName LabelType


withLineNumber ::
  (Linenumber -> t1 -> Instruction args -> t2) ->
  t1 ->
  InstructionPos args ->
  t2
withLineNumber f state InstructionPos {instruction, lineNumber} =
  f lineNumber state instruction

addFail :: CheckFailure -> State a -> State a
addFail failure state@(State fails _) =
  state
    { failures =
        fails
          Seq.|> failure
    }

emptyState :: a -> State a
emptyState = State Seq.empty

simpleState :: State ()
simpleState = State Seq.empty ()

modify :: (a -> a) -> State a -> State a
modify f s@(State _ st) = s {state = f st}

replaceWith :: a -> State a -> State a
replaceWith newState s = s {state = newState}

type Rule args = Foldl.Fold (InstructionPos args) Failures

-- | A simple rule that can be implemented in terms of returning True or False for each instruction
-- If you need to calculate some state to decide upon past information, use 'customRule'
simpleRule ::
  -- | rule code
  RuleCode ->
  -- | severity for the rule
  DLSeverity ->
  -- | failure message for the rule
  Text.Text ->
  -- | step calculation for the rule. Returns True or False for each line in the dockerfile depending on its validity.
  (Instruction args -> Bool) ->
  Rule args
simpleRule code severity message checker = customRule step simpleState
  where
    step line s instr
      | checker instr = s
      | otherwise = s |> addFail (CheckFailure code severity message line)

-- | A rule that accumulates a State a. The state contains the collection of failed lines and a custom data
-- type that can be used to track properties for the rule. Each step always returns the new State, which offers
-- the ability to both accumulate properties and mark failures for every given instruction.
customRule ::
  (Linenumber -> State a -> Instruction args -> State a) ->
  State a ->
  Rule args
customRule step initial = veryCustomRule step initial failures

-- | Similarly to 'customRule', it returns a State a for each step, but it has the ability to run a
-- done callback as the last step of the rule. The done callback can be used to transform the state
-- and mark failures for any arbitrary line in the input. This helper is meant for rules that need
-- to do lookahead. Instead of looking ahead, the state should store the facts and make a decision about
-- them once the input is finished.
veryCustomRule ::
  -- | step calculation for the rule. Called for each instruction in the docker file
  -- it must return the state after being modified by the rule
  (Linenumber -> State a -> Instruction args -> State a) ->
  -- | initial state
  State a ->
  -- | done callaback. It is passed the final accumulated state and it should return all failures
  -- found by the rule
  (State a -> Failures) ->
  Rule args
veryCustomRule step = Foldl.Fold (withLineNumber step)

foldArguments :: (a -> b) -> Arguments a -> b
foldArguments applyRule args =
  case args of
    ArgumentsText as -> applyRule as
    ArgumentsList as -> applyRule as

-- | Returns the result of running the check function on the image alias
--   name, if the passed instruction is a FROM instruction with a stage alias.
--   Otherwise, returns True.
aliasMustBe :: (Text.Text -> Bool) -> Instruction a -> Bool
aliasMustBe predicate fromInstr =
  case fromInstr of
    From BaseImage {alias = Just (ImageAlias as)} -> predicate as
    _ -> True

archiveFileFormatExtensions :: [Text.Text]
archiveFileFormatExtensions =
  [ ".tar",
    ".Z",
    ".bz2",
    ".gz",
    ".lz",
    ".lzma",
    ".tZ",
    ".tb2",
    ".tbz",
    ".tbz2",
    ".tgz",
    ".tlz",
    ".tpz",
    ".txz",
    ".xz"
  ]

dropQuotes :: Text -> Text
dropQuotes = Text.dropAround quotes
  where
    quotes '\"' = True
    quotes '\'' = True
    quotes _ = False


-- | Unwraps ONBUILD instructions and applies the rule to the content
--
onbuild :: Rule args -> Rule args
onbuild rule =
  Foldl.prefilter isOnbuild (Foldl.premap unwrapOnbuild rule)
  where
    isOnbuild InstructionPos {instruction = OnBuild {}} = True
    isOnbuild _ = False

    unwrapOnbuild inst@InstructionPos {instruction = OnBuild i} = inst {instruction = i}
    unwrapOnbuild inst = inst
