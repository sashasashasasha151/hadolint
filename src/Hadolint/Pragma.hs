module Hadolint.Pragma
  ( ignored,
    stageIgnored,
    globalIgnored,
    parseIgnorePragma,
    parseShell
  )
  where

import Data.Functor.Identity (Identity)
import Data.List.NonEmpty (NonEmpty ((:|)))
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
      case parseIgnorePragma comment of
        Just ignores -> Map.insert (line + 1) (ruleSet ignores) acc
        Nothing -> acc
    parse acc _ = acc

stageIgnored :: Foldl.Fold (InstructionPos Text) (Map.IntMap (Set.Set RuleCode))
stageIgnored = Foldl.Fold parse mempty id
  where
    parse acc InstructionPos { instruction = Comment comment, lineNumber = line } =
      case parseStageIgnorePragma comment of
        Just ignores -> Map.insert (line + 1) (ruleSet ignores) acc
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
        Just ignores -> Set.union (ruleSet ignores) acc
        Nothing -> acc
    parse acc _ = acc

ruleSet :: NonEmpty RuleCode -> Set.Set RuleCode
ruleSet = Set.fromList . NonEmpty.toList

-- | The rules named by a @# hadolint ignore=...@ comment. A pragma that
-- parses always names at least one rule, and the type says so.
parseIgnorePragma :: Text -> Maybe (NonEmpty RuleCode)
parseIgnorePragma = Megaparsec.parseMaybe ignoreParser

parseStageIgnorePragma :: Text -> Maybe (NonEmpty RuleCode)
parseStageIgnorePragma = Megaparsec.parseMaybe stageIgnoreParser

parseGlobalIgnorePragma :: Text -> Maybe (NonEmpty RuleCode)
parseGlobalIgnorePragma = Megaparsec.parseMaybe globalIgnoreParser

ignoreParser :: Megaparsec.Parsec DockerfileError Text (NonEmpty RuleCode)
ignoreParser = hadolintPragma >> ignore

stageIgnoreParser :: Megaparsec.Parsec DockerfileError Text (NonEmpty RuleCode)
stageIgnoreParser = hadolintPragma >> stage >> ignore

globalIgnoreParser :: Megaparsec.Parsec DockerfileError Text (NonEmpty RuleCode)
globalIgnoreParser = hadolintPragma >> global >> ignore

hadolintPragma :: Megaparsec.Parsec DockerfileError Text Text
hadolintPragma = spaces >> string "hadolint" >> spaces1

stage :: Megaparsec.Parsec DockerfileError Text Text
stage = string "stage" >> spaces1

global :: Megaparsec.Parsec DockerfileError Text Text
global = string "global" >> spaces1

ignore :: Megaparsec.Parsec DockerfileError Text (NonEmpty RuleCode)
ignore = string "ignore" >> spaces >> string "=" >> spaces >> ruleList

-- | One or more rule names separated by commas (what @sepBy1@ parses, but
-- keeping the fact that there is a first one).
ruleList :: Megaparsec.Parsec DockerfileError Text (NonEmpty RuleCode)
ruleList = (:|) <$> rule <*> Megaparsec.many (separator >> rule)
  where
    rule = RuleCode <$> ruleName
    separator = spaces >> string "," >> spaces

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
