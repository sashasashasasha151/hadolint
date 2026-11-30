module Hadolint.Formatter.Format
  ( OutputFormat (..),
    outputFormatName,
    Result (..),
    parseErrorCode,
    Text.Megaparsec.Error.errorBundlePretty,
    errorMessage,
    errorMessageLine,
    errorPosition,
    errorPositionPretty,
    severityText,
    stripNewlines,
    readMaybeOutputFormat,
    toResult,
  )
where

import Data.Default
import Data.List (find)
import Data.Sequence (Seq)
import Data.Text (Text)
import Prettyprinter (Pretty, pretty)
import Data.YAML
import Text.Megaparsec (TraversableStream (..), pstateSourcePos)
import Text.Megaparsec.Error
import Text.Megaparsec.Pos (SourcePos, sourcePosPretty)
import Text.Megaparsec.Stream (VisualStream)
import qualified Data.List.NonEmpty as NE
import qualified Data.Sequence as Seq
import qualified Data.Text as Text
import qualified Hadolint.Rule

data OutputFormat
  = Checkstyle
  | Codacy
  | CodeclimateJson
  | GitLabCodeclimateJson
  | Gnu
  | JUnit
  | Json
  | Sarif
  | SonarQube
  | TTY
  deriving (Eq, Show, Enum, Bounded)

-- | The name of an output format, as used on the command line, in the config
-- file and in @HADOLINT_FORMAT@. 'readMaybeOutputFormat' and the 'Pretty'
-- instance are derived from it, so every format has exactly one name.
outputFormatName :: OutputFormat -> Text
outputFormatName Checkstyle = "checkstyle"
outputFormatName Codacy = "codacy"
outputFormatName CodeclimateJson = "codeclimate"
outputFormatName GitLabCodeclimateJson = "gitlab_codeclimate"
outputFormatName Gnu = "gnu"
outputFormatName JUnit = "junit"
outputFormatName Json = "json"
outputFormatName Sarif = "sarif"
outputFormatName SonarQube = "sonarqube"
outputFormatName TTY = "tty"

instance Pretty OutputFormat where
  pretty = pretty . outputFormatName

-- | The last format wins. There is deliberately no 'Monoid' instance: no
-- format is a right identity for this operation.
instance Semigroup OutputFormat where
  _ <> f = f

instance FromYAML OutputFormat where
  parseYAML = withOutputFormat pure

withOutputFormat ::
  (OutputFormat -> Parser a) ->
  Node Pos ->
  Parser a
withOutputFormat f v@(Scalar _ (SStr b)) =
  case readMaybeOutputFormat b of
    Just out -> f out
    Nothing -> typeMismatch "output format" v
withOutputFormat _ v = typeMismatch "output format" v

instance Default OutputFormat where
  def = TTY

-- | Inverse of 'outputFormatName'.
readMaybeOutputFormat :: Text -> Maybe OutputFormat
readMaybeOutputFormat t = find ((== t) . outputFormatName) [minBound .. maxBound]


data Result s e = Result
  { fileName :: Text.Text,
    errors :: Seq (ParseErrorBundle s e),
    checks :: Hadolint.Rule.Failures
  }

-- | The code under which every formatter reports a Dockerfile parse error.
parseErrorCode :: Hadolint.Rule.RuleCode
parseErrorCode = "DL1000"

toResult :: Text.Text -> Either (ParseErrorBundle s e) Hadolint.Rule.Failures -> Result s e
toResult file res =
  case res of
    Left err -> Result file (Seq.singleton err) mempty
    Right c -> Result file mempty (Seq.unstableSort c)

-- | The severity as shown in reports: its name, except that 'DLIgnoreC',
-- which is filtered out before reporting, is shown as an empty string.
severityText :: Hadolint.Rule.DLSeverity -> Text.Text
severityText s =
  case s of
    Hadolint.Rule.DLIgnoreC -> ""
    _ -> Hadolint.Rule.severityName s

stripNewlines :: String -> String
stripNewlines =
  map
    ( \c ->
        if c == '\n'
          then ' '
          else c
    )

errorMessageLine :: (VisualStream s, TraversableStream s, ShowErrorComponent e) => ParseErrorBundle s e -> String
errorMessageLine err@(ParseErrorBundle e _) =
  errorPositionPretty err ++ " " ++ parseErrorTextPretty (NE.head e)

errorMessage :: (VisualStream s, ShowErrorComponent e) => ParseErrorBundle s e -> String
errorMessage (ParseErrorBundle e _) =
  reverse . dropWhile (== '\n') . reverse $ parseErrorTextPretty (NE.head e)

errorPositionPretty :: TraversableStream s => ParseErrorBundle s e -> String
errorPositionPretty err = sourcePosPretty (errorPosition err)

errorPosition :: TraversableStream s => ParseErrorBundle s e -> Text.Megaparsec.Pos.SourcePos
errorPosition (ParseErrorBundle e s) =
  let (_, posState) = reachOffset (errorOffset (NE.head e)) s
   in pstateSourcePos posState
