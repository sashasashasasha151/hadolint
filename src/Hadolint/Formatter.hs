module Hadolint.Formatter
  ( OutputFormat (..),
    Result (..),
    Outcome (..),
    write,
    readMaybeOutputFormat,
  )
where

import Data.Text (Text)
import Hadolint.Formatter.Format
import Language.Docker.Parser (DockerfileError)
import qualified Hadolint.Formatter.Checkstyle as FormatCheckstyle
import qualified Hadolint.Formatter.Codacy as FormatCodacy
import qualified Hadolint.Formatter.Codeclimate as FormatCodeclimate
import qualified Hadolint.Formatter.Gnu as FormatGnu
import qualified Hadolint.Formatter.JUnit as FormatJUnit
import qualified Hadolint.Formatter.Json as FormatJson
import qualified Hadolint.Formatter.Sarif as FormatSarif
import qualified Hadolint.Formatter.SonarQube as FormatSonarQube
import qualified Hadolint.Formatter.TTY as FormatTTY
import System.IO


-- | Where a report goes. On the command line, @-o -@ means standard output.
data OutputDestination
  = Stdout
  | OutputFile FilePath

outputDestination :: FilePath -> OutputDestination
outputDestination "-" = Stdout
outputDestination path = OutputFile path


hWrite :: Foldable f =>
  Handle ->
  OutputFormat ->
  ColorMode ->
  Maybe FilePath ->
  f (Result Text DockerfileError) ->
  IO ()
hWrite handle format colorMode filePathInReport allResults =
  case format of
    Checkstyle -> FormatCheckstyle.hWrite handle allResults filePathInReport
    Codacy -> FormatCodacy.hWrite handle allResults
    CodeclimateJson -> FormatCodeclimate.hWrite handle allResults filePathInReport
    GitLabCodeclimateJson -> FormatCodeclimate.hWriteGitLab handle allResults filePathInReport
    Gnu -> FormatGnu.hWrite handle allResults
    JUnit -> FormatJUnit.hWrite handle allResults filePathInReport
    Json -> FormatJson.hWrite handle allResults
    Sarif -> FormatSarif.hWrite handle allResults
    SonarQube -> FormatSonarQube.hWrite handle allResults filePathInReport
    TTY -> FormatTTY.hWrite handle allResults colorMode


write :: Foldable f =>
  [FilePath] ->
  [OutputFormat] ->
  Bool ->
  Maybe FilePath ->
  f (Result Text DockerfileError) ->
  IO ()
write paths formats nocolor filePathInReport allResults =
  mapM_ writeTo ziplist
  where
    colorMode = colorModeFromNoColor nocolor
    ziplist = zipWithDef Stdout TTY (map outputDestination paths) formats
    writeTo ( Stdout, f ) = hWrite stdout f colorMode filePathInReport allResults
    writeTo ( OutputFile p, f ) =
      withFile p WriteMode (\h -> hWrite h f colorMode filePathInReport allResults)


zipWithDef :: a -> b -> [a] -> [b] -> [(a, b)]
zipWithDef defP defF []     []     = [(defP, defF)]
zipWithDef defP _    []     [f]    = [(defP, f)]
zipWithDef _    defF [p]    []     = [(p, defF)]
zipWithDef _    _    [p]    [f]    = [(p, f)]
zipWithDef defP defF []     (f:fs) = (defP, f):zipWithDef defP defF [] fs
zipWithDef defP defF (p:ps) []     = (p, defF):zipWithDef defP defF ps []
zipWithDef defP defF (p:ps) (f:fs) = (p, f):zipWithDef defP defF ps fs
