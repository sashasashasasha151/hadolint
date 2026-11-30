module Hadolint.Formatter.Format
  ( OutputFormat (..),
    Result (..),
    Text.Megaparsec.Error.errorBundlePretty,
    outputFormatName,
    errorMessage,
    errorMessageLine,
    errorPosition,
    errorPositionPretty,
    severityText,
    stripNewlines,
    readMaybeOutputFormat,
    reportedFileName,
    toResult,
  )
where

import Data.Default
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

-- | The one name of each output format. Parsing and printing are both defined
-- in terms of this function, so they cannot disagree, and a new constructor
-- is reported here as a missing case.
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

instance Semigroup OutputFormat where
  _ <> f = f

instance Monoid OutputFormat where
  mempty = TTY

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

readMaybeOutputFormat :: Text -> Maybe OutputFormat
readMaybeOutputFormat t =
  lookup t [(outputFormatName f, f) | f <- [minBound .. maxBound]]


data Result s e = Result
  { fileName :: Text.Text,
    errors :: Seq (ParseErrorBundle s e),
    checks :: Hadolint.Rule.Failures
  }

toResult :: Text.Text -> Either (ParseErrorBundle s e) Hadolint.Rule.Failures -> Result s e
toResult file res =
  case res of
    Left err -> Result file (Seq.singleton err) mempty
    Right c -> Result file mempty (Hadolint.Rule.sortFailures c)

-- | The file name to use in a report: the one given with
-- @--file-path-in-report@ if there is one, otherwise the name of the file
-- that was linted.
reportedFileName :: Maybe FilePath -> Result s e -> Text.Text
reportedFileName filePathInReport result =
  maybe (fileName result) Text.pack filePathInReport

severityText :: Hadolint.Rule.DLSeverity -> Text.Text
severityText s =
  case s of
    -- A failure with this severity is filtered out before it is reported,
    -- unless a formatter is called directly; it has no name in a report.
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
