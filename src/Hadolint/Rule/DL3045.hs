module Hadolint.Rule.DL3045 (rule) where

import qualified Data.Char as Char
import qualified Data.Text as Text
import Hadolint.Rule
import qualified Hadolint.Rule.Common.StageFlag as StageFlag
import Language.Docker.Syntax

rule :: Rule args
rule = customRule check (emptyState StageFlag.noStage)
  where
    code = "DL3045"
    severity = DLWarningC
    message = "`COPY` to a relative destination without `WORKDIR` set."

    check _ st (From from) = st |> modify (StageFlag.enterStage from)
    check _ st (Workdir _) = st |> modify StageFlag.setFlag
    check line st (Copy (CopyArgs _ (TargetPath dest)) _)
      | StageFlag.isFlagSet (state st) = st -- workdir has been set
      | "/" `Text.isPrefixOf` Text.dropAround quotePredicate dest = st -- absolute dest. normal
      | isWindowsAbsolute (Text.dropAround quotePredicate dest) = st -- absolute dest. windows
      | "$" `Text.isPrefixOf` Text.dropAround quotePredicate dest = st -- dest is a variable
      | otherwise = st |> addFail CheckFailure {..}
    check _ st _ = st
{-# INLINEABLE rule #-}

quotePredicate :: Char -> Bool
quotePredicate c
  | c == '"' = True
  | c == '\'' = True
  | otherwise = False

isWindowsAbsolute :: Text.Text -> Bool
isWindowsAbsolute path
  | Just (d, r1) <- Text.uncons path,
    Just (c, _) <- Text.uncons r1,
    Char.isLetter d && ':' == c = True
  | otherwise = False
