module Hadolint.Formatter.SonarQube
  ( hWrite )
where

import qualified Control.Foldl as Foldl
import Data.Aeson hiding (Result)
import qualified Data.ByteString.Lazy.Char8 as B
import Data.Sequence (Seq)
import qualified Data.Text as Text
import Hadolint.Formatter.Format
  ( Result (..),
    checks,
    errorPosition,
    errorMessage,
    errors
  )
import Hadolint.Finding (Finding (..), Severity (..))
import Hadolint.Rule (unRuleCode)
import System.IO
import Text.Megaparsec (TraversableStream)
import Text.Megaparsec.Error
import Text.Megaparsec.Pos
  ( sourceColumn,
    sourceLine,
    unPos
  )
import Text.Megaparsec.Stream (VisualStream)


data SonarQubeFormat s e
  = SonarQubeCheck Text.Text Finding
  | SonarQubeError Text.Text (ParseErrorBundle s e)

instance (VisualStream s,
  TraversableStream s,
  ShowErrorComponent e) => ToJSON (SonarQubeFormat s e) where
  toJSON (SonarQubeCheck filename Finding {..}) =
    object
      [ "engineId" .= Text.pack "Hadolint",
        "ruleId" .= unRuleCode code,
        "severity" .= toSeverity severity,
        "type" .= toType severity,
        "primaryLocation" .= object
          [ "message" .= message,
            "filePath" .= filename,
            "textRange" .= object
              [ "startLine" .= line,
                "endLine" .= line,
                "startColumn" .= (0 :: Int),
                "endColumn" .= (1 :: Int)
              ]
          ]
      ]
  toJSON (SonarQubeError filename err) =
    object
      [ "engineId" .= Text.pack "Hadolint",
        "ruleId" .= Text.pack "DL1000",
        "severity" .= Text.pack "BLOCKER",
        "type" .= Text.pack "BUG",
        "primaryLocation" .= object
          [ "message" .= errorMessage err,
            "filePath" .= filename,
            "textRange" .= object
              [ "startLine" .= linenumber,
                "endLine" .= linenumber,
                "startColumn" .= column,
                "endColumn" .= column
              ]
          ]
      ]
    where
      pos = errorPosition err
      linenumber = unPos $ sourceLine pos
      column = unPos $ sourceColumn pos


formatResult :: Maybe FilePath -> Result s e -> Seq (SonarQubeFormat s e)
formatResult filePathInReport result@(Result filename _) = allMessages
  where
    allMessages = errorMessages <> checkMessages
    errorMessages = fmap (SonarQubeError filepath) (errors result)
    checkMessages = fmap (SonarQubeCheck filepath) (checks result)
    filepath = if null filePathInReport then filename else getFilePath filePathInReport

hWrite ::
  ( VisualStream s,
    TraversableStream s,
    ShowErrorComponent e,
    Foldable f
  ) =>
  Handle -> f (Result s e) -> Maybe FilePath -> IO ()
hWrite handle results filePathInReport =
  B.hPutStr handle . encode $ object [ "issues" .= flattened ]
  where
    flattened = Foldl.fold (Foldl.premap (formatResult filePathInReport) Foldl.mconcat) results

toType :: Severity -> Text.Text
toType SevError = "BUG"
toType SevWarning = "CODE_SMELL"
toType SevInfo = "CODE_SMELL"
toType SevStyle = "CODE_SMELL"

toSeverity :: Severity -> Text.Text
toSeverity SevError = "CRITICAL"
toSeverity SevWarning = "MAJOR"
toSeverity SevInfo = "MINOR"
toSeverity SevStyle = "INFO"

getFilePath :: Maybe FilePath -> Text.Text
getFilePath Nothing = ""
getFilePath (Just filePath) = toText [ filePath ]

toText :: [FilePath] -> Text.Text
toText = foldMap Text.pack
