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
import qualified Data.Set as Set
import qualified Data.Text as Text
import qualified Data.YAML as Yaml

infixl 0 |>

(|>) :: a -> (a -> b) -> b
x |> f = f x

data DLSeverity
  = DLErrorC
  | DLWarningC
  | DLInfoC
  | DLStyleC
  | DLIgnoreC
  deriving (Eq, Ord, Show, Enum, Bounded, Generic)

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

-- | The name of a severity in configuration and verbose output. This is the
-- only place the names are written down: 'readEitherSeverity' and the
-- 'Pretty' instance are both derived from it, so a severity that can be
-- printed can always be read back.
severityName :: DLSeverity -> Text
severityName DLErrorC = "error"
severityName DLWarningC = "warning"
severityName DLInfoC = "info"
severityName DLStyleC = "style"
severityName DLIgnoreC = "ignore"

-- | Finds the value whose name, as given by the naming function, is the
-- given text. Reading a name back is defined in terms of writing it, so the
-- two cannot disagree and a new constructor cannot be left out of the reader.
readByName :: (Bounded a, Enum a) => (a -> Text) -> Text -> Maybe a
readByName name t = lookup t [(name x, x) | x <- [minBound .. maxBound]]

readEitherSeverity :: Text -> Either String DLSeverity
readEitherSeverity "none" = Right DLIgnoreC -- alias of "ignore"
readEitherSeverity t =
  maybe (Left ("Invalid severity: " ++ unpack t)) Right (readByName severityName t)

readMaybeSeverity :: Text -> Maybe DLSeverity
readMaybeSeverity = either (const Nothing) Just . readEitherSeverity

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


-- | There is deliberately no 'Ord' instance. Failures are put in order by
-- line for reporting ('compareLine'), but two different failures on the same
-- line are not equal, so an instance that only looked at the line would
-- disagree with 'Eq' and make a @Set CheckFailure@ keep one failure per line.
data CheckFailure = CheckFailure
  { code :: RuleCode,
    severity :: DLSeverity,
    message :: Text.Text,
    line :: Linenumber
  }
  deriving (Show, Eq)

-- | The order in which failures are reported: by line number only.
compareLine :: CheckFailure -> CheckFailure -> Ordering
compareLine a b = line a `compare` line b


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

-- | The name of a label type in configuration and verbose output. Like
-- 'severityName', this is the single table that both the reader and the
-- 'Pretty' instance use.
labelTypeName :: LabelType -> Text
labelTypeName Email = "email"
labelTypeName GitHash = "hash"
labelTypeName RawText = "text"
labelTypeName Rfc3339 = "rfc3339"
labelTypeName SemVer = "semver"
labelTypeName Spdx = "spdx"
labelTypeName Url = "url"

readEitherLabelType :: Text -> Either Text LabelType
readEitherLabelType "" = Right RawText -- no type given means free text
readEitherLabelType t =
  maybe (Left ("invalid label type: " <> t)) Right (readByName labelTypeName t)

-- | Reads one @name:type@ entry of a label schema, as given to
-- @--require-label@ and in @HADOLINT_REQUIRE_LABELS@. Everything before the
-- first colon is the label name; a missing type means 'RawText'.
readEitherLabelSchemaEntry :: Text -> Either Text (LabelName, LabelType)
readEitherLabelSchemaEntry entry =
  case Text.breakOn ":" entry of
    (name, rest) -> (name,) <$> readEitherLabelType (Text.drop 1 rest)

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

-- | Adds one failure for each of the given lines, in ascending order. This is
-- for rules that only know at the end of the file which lines to report:
-- they collect the lines in a set, so each line is reported once.
addFailsOnLines ::
  (Linenumber -> CheckFailure) -> Set.Set Linenumber -> Failures -> Failures
addFailsOnLines failOnLine ls fails =
  Set.foldl' (\acc l -> acc Seq.|> failOnLine l) fails ls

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
onbuild (Foldl.Fold step initial extract) = Foldl.Fold onbuildStep initial extract
  where
    -- Filtering and unwrapping are one pattern match, so the rule cannot be
    -- handed an instruction that was not inside an ONBUILD.
    onbuildStep acc inst@InstructionPos {instruction = OnBuild i} =
      step acc inst {instruction = i}
    onbuildStep acc _ = acc
