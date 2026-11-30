module Hadolint.Pragma
  ( LineIgnores,
    StageIgnores,
    ignored,
    stageIgnored,
    globalIgnored,
    ignoredOnLine,
    ignoredInStageOf,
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
import qualified Data.Set as Set
import qualified Text.Megaparsec as Megaparsec
import qualified Text.Megaparsec.Char as Megaparsec


-- | Rules ignored by `# hadolint ignore=...`, keyed by the one line each
-- pragma applies to: the line right after the comment. Read it with
-- 'ignoredOnLine' only.
newtype LineIgnores = LineIgnores (Map.IntMap (Set.Set RuleCode))

-- | Rules ignored by `# hadolint stage ignore=...`, keyed by the line where
-- a stage's ignore set starts: the line after such a pragma, or the line of a
-- `FROM` that has none. Read it with 'ignoredInStageOf' only.
newtype StageIgnores = StageIgnores (Map.IntMap (Set.Set RuleCode))

-- | The rules ignored on exactly this line.
ignoredOnLine :: Linenumber -> LineIgnores -> Set.Set RuleCode
ignoredOnLine line (LineIgnores m) = Map.findWithDefault Set.empty line m

-- | The rules ignored for the stage this line belongs to: the entry with the
-- greatest starting line strictly below the given line.
ignoredInStageOf :: Linenumber -> StageIgnores -> Set.Set RuleCode
ignoredInStageOf line (StageIgnores m) = do
  let ls = 0:[x | x <- Map.keys m, x < line]
  case Map.lookup (last ls) m of
    Just set -> set
    _ -> Set.empty

ignored :: Foldl.Fold (InstructionPos Text) LineIgnores
ignored = Foldl.Fold parse mempty LineIgnores
  where
    parse acc InstructionPos {instruction = Comment comment, lineNumber = line} =
      case parseIgnorePragma comment of
        Just ignores -> Map.insert (line + 1) (toSet ignores) acc
        Nothing -> acc
    parse acc _ = acc

stageIgnored :: Foldl.Fold (InstructionPos Text) StageIgnores
stageIgnored = Foldl.Fold parse mempty StageIgnores
  where
    parse acc InstructionPos { instruction = Comment comment, lineNumber = line } =
      case parseStageIgnorePragma comment of
        Just ignores -> Map.insert (line + 1) (toSet ignores) acc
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
        Just ignores -> Set.union (toSet ignores) acc
        Nothing -> acc
    parse acc _ = acc

toSet :: NonEmpty RuleCode -> Set.Set RuleCode
toSet = Set.fromList . foldr (:) []

-- | The rules named by an ignore pragma. A pragma always names at least one.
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

-- | One rule name, then any number of comma separated further ones.
ruleList :: Megaparsec.Parsec DockerfileError Text (NonEmpty RuleCode)
ruleList = (:|) <$> ruleName <*> Megaparsec.many ( separator >> ruleName )
  where
    separator = spaces >> string "," >> spaces

ruleName :: Megaparsec.ParsecT DockerfileError Text Identity RuleCode
ruleName =
  RuleCode
    <$> Megaparsec.takeWhile1P Nothing (\c -> c `elem` Set.fromList "DLSC0123456789")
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
