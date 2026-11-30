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
import Data.List.NonEmpty (NonEmpty (..))
import Data.Text (Text)
import Hadolint.Rule (RuleCode (..))
import Language.Docker.Syntax
import Language.Docker.Parser (DockerfileError)
import qualified Control.Foldl as Foldl
import qualified Data.IntMap.Strict as Map
import qualified Data.List.NonEmpty as NonEmpty
import qualified Data.Set as Set
import qualified Text.Megaparsec as Megaparsec
import qualified Text.Megaparsec.Char as Megaparsec


-- | The rules switched off by inline pragmas (@# hadolint ignore=...@), keyed
-- by the line the pragma applies to, i.e. the line right after the comment.
--
-- The representation is the same as that of 'StageIgnores', but the two
-- tables are keyed by different things and must be queried differently, so
-- they are distinct, abstract types: the only way to read one is its own
-- lookup function.
newtype LineIgnores = LineIgnores (Map.IntMap (Set.Set RuleCode))

-- | The rules switched off by stage pragmas (@# hadolint stage ignore=...@),
-- keyed by the line on which the stage they apply to begins. Every stage has
-- an entry, possibly an empty one.
newtype StageIgnores = StageIgnores (Map.IntMap (Set.Set RuleCode))

-- | The rules an inline pragma switches off on exactly this line.
ignoredOnLine :: Linenumber -> LineIgnores -> Set.Set RuleCode
ignoredOnLine line (LineIgnores m) =
  case Map.lookup line m of
    Just set -> set
    _ -> Set.empty

-- | The rules a stage pragma switches off for the stage the line belongs to:
-- the entry of the last stage that begins before the line.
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
      case Megaparsec.parseMaybe ignoreParser comment of
        Just ignores -> Map.insert (line + 1) (ruleSet ignores) acc
        Nothing -> acc
    parse acc _ = acc

stageIgnored :: Foldl.Fold (InstructionPos Text) StageIgnores
stageIgnored = Foldl.Fold parse mempty StageIgnores
  where
    parse acc InstructionPos { instruction = Comment comment, lineNumber = line } =
      case Megaparsec.parseMaybe stageIgnoreParser comment of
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
      case Megaparsec.parseMaybe globalIgnoreParser comment of
        Just ignores -> Set.union (ruleSet ignores) acc
        Nothing -> acc
    parse acc _ = acc

ruleSet :: NonEmpty RuleCode -> Set.Set RuleCode
ruleSet = Set.fromList . NonEmpty.toList

-- | The rule names of an inline ignore pragma, as written.
parseIgnorePragma :: Text -> Maybe [Text]
parseIgnorePragma =
  fmap (fmap unRuleCode . NonEmpty.toList) . Megaparsec.parseMaybe ignoreParser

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

-- | One or more rule codes, separated by commas. An ignore pragma without any
-- rule does not parse, and the type keeps that fact for the consumers.
ruleList :: Megaparsec.Parsec DockerfileError Text (NonEmpty RuleCode)
ruleList = (:|) <$> ruleCode <*> Megaparsec.many (separator >> ruleCode)
  where
    separator = spaces >> string "," >> spaces
    ruleCode = RuleCode <$> ruleName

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
