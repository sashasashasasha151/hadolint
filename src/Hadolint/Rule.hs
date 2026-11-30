module Hadolint.Rule where

import Data.Bifunctor (second)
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

-- | The severity of a rule violation.
--
-- The order of the constructors is the order of severity, most severe first.
-- The derived 'Ord' instance is what the failure threshold compares with, so
-- a new severity has to be inserted at its rank, not appended.
data DLSeverity
  = DLErrorC
  | DLWarningC
  | DLInfoC
  | DLStyleC
  | DLIgnoreC
  deriving (Eq, Ord, Show, Generic, Enum, Bounded)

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

-- | The one name of each severity. Parsing and printing are both defined in
-- terms of this function, so they cannot disagree, and a new constructor is
-- reported here as a missing case.
severityName :: DLSeverity -> Text
severityName DLErrorC = "error"
severityName DLWarningC = "warning"
severityName DLInfoC = "info"
severityName DLStyleC = "style"
severityName DLIgnoreC = "ignore"

readMaybeSeverity :: Text -> Maybe DLSeverity
readMaybeSeverity "none" = Just DLIgnoreC -- the only alias
readMaybeSeverity t = lookup t [(severityName s, s) | s <- [minBound .. maxBound]]

readEitherSeverity :: Text -> Either String DLSeverity
readEitherSeverity t =
  maybe (Left ("Invalid severity: " ++ unpack t)) Right (readMaybeSeverity t)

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

-- There is deliberately no 'Ord' instance for 'CheckFailure'. Failures are
-- reported sorted by line, but the line is only a sort key: two different
-- failures on the same line are not equal, so an instance comparing lines
-- would make a 'Data.Set.Set' or a 'Data.Map.Map' silently merge them. Use
-- 'sortFailures' to put failures in report order.

-- | Puts failures in the order they are reported in: by line. The relative
-- order of failures on the same line is unspecified but deterministic.
sortFailures :: Failures -> Failures
sortFailures = Seq.unstableSortBy (\a b -> line a `compare` line b)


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

-- | The one name of each label type; see 'severityName'.
labelTypeName :: LabelType -> Text
labelTypeName Email = "email"
labelTypeName GitHash = "hash"
labelTypeName RawText = "text"
labelTypeName Rfc3339 = "rfc3339"
labelTypeName SemVer = "semver"
labelTypeName Spdx = "spdx"
labelTypeName Url = "url"

readEitherLabelType :: Text -> Either Text LabelType
readEitherLabelType "" = Right RawText -- a label without a type is free text
readEitherLabelType t =
  maybe (Left ("invalid label type: " <> t)) Right $
    lookup t [(labelTypeName lt, lt) | lt <- [minBound .. maxBound]]

-- | Reads one @name:type@ entry of a label schema, as given to
-- @--require-label@ and in @HADOLINT_REQUIRE_LABELS@. Everything up to the
-- first colon is the label name.
readEitherLabelSchemaEntry :: Text -> Either String (LabelName, LabelType)
readEitherLabelSchemaEntry l =
  case second (readEitherLabelType . Text.drop 1) $ Text.breakOn ":" l of
    (ln, Right lt) -> Right (ln, lt)
    (_, Left e) -> Left (unpack e)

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
