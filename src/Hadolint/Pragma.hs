module Hadolint.Pragma
  ( ignored,
    stageIgnored,
    globalIgnored,
    parseIgnorePragma,
    parseShell
  )
  where

import Data.Functor.Identity (Identity)
import Data.List.NonEmpty (NonEmpty (..))
import Data.Text (Text)
import Hadolint.Rule (RuleCode (RuleCode))
import Language.Docker.Syntax
import Language.Docker.Parser (DockerfileError)
import qualified Control.Foldl as Foldl
import qualified Data.IntMap.Strict as Map
import qualified Data.List.NonEmpty as NonEmpty
import qualified Data.Set as Set
import qualified Text.Megaparsec as Megaparsec
import qualified Text.Megaparsec.Char as Megaparsec


ignored :: Foldl.Fold (InstructionPos Text) (Map.IntMap (Set.Set RuleCode))
ignored = Foldl.Fold parse mempty id
  where
    parse acc InstructionPos {instruction = Comment comment, lineNumber = line} =
      case parseIgnoreList comment of
        Just ignores -> Map.insert (line + 1) (ruleCodes ignores) acc
        Nothing -> acc
    parse acc _ = acc

stageIgnored :: Foldl.Fold (InstructionPos Text) (Map.IntMap (Set.Set RuleCode))
stageIgnored = Foldl.Fold parse mempty id
  where
    parse acc InstructionPos { instruction = Comment comment, lineNumber = line } =
      case parseStageIgnorePragma comment of
        Just ignores -> Map.insert (line + 1) (ruleCodes ignores) acc
        Nothing -> acc
    parse acc InstructionPos { instruction = From _ , lineNumber = line } =
      case Map.lookup line acc of
        Just _ -> acc
        _ -> Map.insert line mempty acc
    parse acc _ = acc

globalIgnored :: Foldl.Fold (InstructionPos Text) (Set.Set RuleCode)
globalIgnored = Foldl.Fold parse mempty id
  where
    parse acc InstructionPos { instruction = Comment comment } =
      case parseGlobalIgnorePragma comment of
        Just ignores -> Set.union (ruleCodes ignores) acc
        Nothing -> acc
    parse acc _ = acc

ruleCodes :: NonEmpty Text -> Set.Set RuleCode
ruleCodes = Set.fromList . fmap RuleCode . NonEmpty.toList

-- | The rule codes of a @# hadolint ignore=...@ pragma. A pragma always names
-- at least one rule, which the parser guarantees by returning a 'NonEmpty'.
parseIgnorePragma :: Text -> Maybe [Text]
parseIgnorePragma = fmap NonEmpty.toList . parseIgnoreList

parseIgnoreList :: Text -> Maybe (NonEmpty Text)
parseIgnoreList = Megaparsec.parseMaybe ignoreParser

parseStageIgnorePragma :: Text -> Maybe (NonEmpty Text)
parseStageIgnorePragma = Megaparsec.parseMaybe stageIgnoreParser

parseGlobalIgnorePragma :: Text -> Maybe (NonEmpty Text)
parseGlobalIgnorePragma = Megaparsec.parseMaybe globalIgnoreParser

ignoreParser :: Megaparsec.Parsec DockerfileError Text (NonEmpty Text)
ignoreParser = hadolintPragma >> ignore

stageIgnoreParser :: Megaparsec.Parsec DockerfileError Text (NonEmpty Text)
stageIgnoreParser = hadolintPragma >> stage >> ignore

globalIgnoreParser :: Megaparsec.Parsec DockerfileError Text (NonEmpty Text)
globalIgnoreParser = hadolintPragma >> global >> ignore

hadolintPragma :: Megaparsec.Parsec DockerfileError Text Text
hadolintPragma = spaces >> string "hadolint" >> spaces1

stage :: Megaparsec.Parsec DockerfileError Text Text
stage = string "stage" >> spaces1

global :: Megaparsec.Parsec DockerfileError Text Text
global = string "global" >> spaces1

ignore :: Megaparsec.Parsec DockerfileError Text (NonEmpty Text)
ignore = string "ignore" >> spaces >> string "=" >> spaces >> ruleList

-- | Same as @sepBy1 ruleName separator@, but keeps the "at least one" in the type.
ruleList :: Megaparsec.Parsec DockerfileError Text (NonEmpty Text)
ruleList =
  (:|) <$> ruleName <*> Megaparsec.many ( spaces >> string "," >> spaces >> ruleName )

ruleName :: Megaparsec.ParsecT DockerfileError Text Identity (Megaparsec.Tokens Text)
ruleName =
  Megaparsec.takeWhile1P Nothing (\c -> c `elem` Set.fromList "DLSC0123456789")
  <* inlineComment

parseShell :: Text -> Maybe Text
parseShell = Megaparsec.parseMaybe shellParser

shellParser :: Megaparsec.Parsec DockerfileError Text Text
shellParser = hadolintPragma >> string "shell" >> spaces >> string "=" >> spaces >> shellName

shellName :: Megaparsec.ParsecT DockerfileError Text Identity (Megaparsec.Tokens Text)
shellName =
  Megaparsec.takeWhile1P Nothing (\c -> c `notElem` Set.fromList "\n\t ")
  <* inlineComment

inlineComment :: Megaparsec.Parsec DockerfileError Text (Maybe Text)
inlineComment =
  spaces >> Megaparsec.optional ( string "#" >> Megaparsec.takeWhileP Nothing (/= '\n') )

string :: Megaparsec.Tokens Text
  -> Megaparsec.ParsecT DockerfileError Text Identity (Megaparsec.Tokens Text)
string = Megaparsec.string

spaces :: Megaparsec.ParsecT DockerfileError Text Identity (Megaparsec.Tokens Text)
spaces = Megaparsec.takeWhileP Nothing space

spaces1 :: Megaparsec.ParsecT DockerfileError Text Identity (Megaparsec.Tokens Text)
spaces1 = Megaparsec.takeWhile1P Nothing space

space :: Char -> Bool
space c = c == ' ' || c == '\t'
