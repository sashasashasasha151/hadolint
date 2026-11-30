module Hadolint.Rule.DL3023 (rule) where

import Hadolint.Rule
import Language.Docker.Syntax

rule :: Rule args
rule = customRule check (emptyState Nothing)
  where
    code = "DL3023"
    severity = DLErrorC
    message = "`COPY --from` cannot reference its own `FROM` alias"

    -- Remember the base image of the last FROM instruction found
    check _ st (From baseImage) = st |> replaceWith (Just baseImage)
    check line st@(State _ (Just baseImage)) (Copy (CopyArgs _ _) (CopyFlags _ _ _ _ (CopySource stageName) _))
      | aliasMustBe (/= stageName) (From baseImage) = st
      | otherwise = st |> addFail CheckFailure {..}
    -- cannot copy from the same stage!
    check _ st _ = st
{-# INLINEABLE rule #-}
