module Hadolint.Rule
  ( (|>),
    -- * Severities
    DLSeverity (..),
    severityName,
    withSeverity,
    readEitherSeverity,
    readMaybeSeverity,
    -- * Rule codes and failures
    RuleCode (..),
    CheckFailure (..),
    Failures,
    -- * Rule state
    State,
    pattern State,
    failures,
    state,
    addFail,
    modify,
    replaceWith,
    -- * Labels
    LabelName,
    LabelType (..),
    labelTypeName,
    readEitherLabelType,
    withLabelType,
    LabelSchema,
    -- * Building rules
    Rule,
    withLineNumber,
    simpleRule,
    customRule,
    veryCustomRule,
    onbuild,
    -- * Helpers shared by rules
    foldArguments,
    aliasMustBe,
    archiveFileFormatExtensions,
    dropQuotes,
  )
where

import Data.Default
import Data.List (find)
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

data DLSeverity
  = DLErrorC
  | DLWarningC
  | DLInfoC
  | DLStyleC
  | DLIgnoreC
  -- The constructors are declared from most to least severe: the derived 'Ord'
  -- is the severity order that @--failure-threshold@ compares against.
  deriving (Eq, Ord, Show, Generic, Enum, Bounded)

-- | The canonical name of a severity. This is the single source of truth for
-- severity names: the parsers and the 'Pretty' instance below are derived from
-- it, so adding a constructor cannot leave one of them behind.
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

-- | Inverse of 'severityName', plus the alias @none@ for 'DLIgnoreC'.
readMaybeSeverity :: Text -> Maybe DLSeverity
readMaybeSeverity "none" = Just DLIgnoreC
readMaybeSeverity t = find ((== t) . severityName) [minBound .. maxBound]

-- | The last severity wins. There is deliberately no 'Monoid' instance: no
-- severity is a right identity for this operation.
instance Semigroup DLSeverity where _ <> s2 = s2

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

-- | Failures are ordered by line number only, so this is coarser than 'Eq':
-- two different failures on the same line compare 'EQ'. The report order
-- ('Seq.unstableSort' in "Hadolint.Formatter.Format") depends on this, and so
-- does the ShellCheck rule, which collects its findings in a 'Data.Set.Set'.
instance Ord CheckFailure where
  a `compare` b = line a `compare` line b


type Failures = Seq.Seq CheckFailure


-- | The accumulator of a rule: the failures found so far and the rule's own
-- state.
--
-- The constructor is not exported. Rules can read a 'State' (with the 'State'
-- pattern, 'failures' and 'state') but can only change it with 'addFail',
-- 'modify' and 'replaceWith', so a rule cannot drop failures it has already
-- recorded. 'customRule' and 'veryCustomRule' create the initial state.
data State a = MkState Failures a
  deriving (Show)

-- | Read-only view of a 'State': the failures so far and the rule's own state.
pattern State :: Failures -> a -> State a
pattern State fails st <- MkState fails st

{-# COMPLETE State #-}

failures :: State a -> Failures
failures (MkState fails _) = fails

state :: State a -> a
state (MkState _ st) = st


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

-- | The canonical name of a label type. The parser and the 'Pretty' instance
-- are derived from it.
labelTypeName :: LabelType -> Text
labelTypeName RawText = "text"
labelTypeName Url = "url"
labelTypeName Spdx = "spdx"
labelTypeName GitHash = "hash"
labelTypeName Rfc3339 = "rfc3339"
labelTypeName SemVer = "semver"
labelTypeName Email = "email"

-- | Inverse of 'labelTypeName'. The empty name also means 'RawText': the
-- label schema parsers produce it for a label given without a @:type@.
readEitherLabelType :: Text -> Either Text LabelType
readEitherLabelType "" = Right RawText
readEitherLabelType t =
  maybe
    (Left ("invalid label type: " <> t))
    Right
    (find ((== t) . labelTypeName) [minBound .. maxBound])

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
withLineNumber f st InstructionPos {instruction, lineNumber} =
  f lineNumber st instruction

addFail :: CheckFailure -> State a -> State a
addFail failure (MkState fails st) = MkState (fails Seq.|> failure) st

modify :: (a -> a) -> State a -> State a
modify f (MkState fails st) = MkState fails (f st)

replaceWith :: a -> State a -> State a
replaceWith newState (MkState fails _) = MkState fails newState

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
simpleRule code severity message checker = customRule step ()
  where
    step line s instr
      | checker instr = s
      | otherwise = s |> addFail (CheckFailure code severity message line)

-- | A rule that accumulates a State a. The state contains the collection of failed lines and a custom data
-- type that can be used to track properties for the rule. Each step always returns the new State, which offers
-- the ability to both accumulate properties and mark failures for every given instruction.
customRule ::
  (Linenumber -> State a -> Instruction args -> State a) ->
  -- | initial state of the rule
  a ->
  Rule args
customRule step initial = veryCustomRule step initial (const Seq.empty)

-- | Similarly to 'customRule', it returns a State a for each step, but it has the ability to run a
-- done callback as the last step of the rule. The done callback can be used to transform the state
-- and mark failures for any arbitrary line in the input. This helper is meant for rules that need
-- to do lookahead. Instead of looking ahead, the state should store the facts and make a decision about
-- them once the input is finished.
veryCustomRule ::
  -- | step calculation for the rule. Called for each instruction in the docker file
  -- it must return the state after being modified by the rule
  (Linenumber -> State a -> Instruction args -> State a) ->
  -- | initial state of the rule
  a ->
  -- | done callback. It is passed the rule's final state and returns the failures it implies.
  -- They are reported after the failures the step function recorded, which are always kept.
  (a -> Failures) ->
  Rule args
veryCustomRule step initial done =
  Foldl.Fold (withLineNumber step) (MkState Seq.empty initial) finish
  where
    finish (MkState fails st) = fails <> done st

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


-- | Unwraps ONBUILD instructions and applies the rule to the content. All
-- other instructions are skipped, so the wrapped rule only ever sees the
-- contents of ONBUILD instructions.
onbuild :: Rule args -> Rule args
onbuild (Foldl.Fold step initial done) = Foldl.Fold onbuildStep initial done
  where
    onbuildStep acc inst@InstructionPos {instruction = OnBuild i} =
      step acc inst {instruction = i}
    onbuildStep acc _ = acc
