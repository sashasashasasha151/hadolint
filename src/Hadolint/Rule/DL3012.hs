module Hadolint.Rule.DL3012 (rule) where

import Hadolint.Rule
import Language.Docker.Syntax


-- | Whether the current stage already has a `HEALTHCHECK` instruction.
data HasHealthcheck = HasHealthcheck | NoHealthcheck

rule :: Rule args
rule = customRule check (emptyState NoHealthcheck)
  where
    code = "DL3012"
    severity = DLErrorC
    message = "Multiple `HEALTHCHECK` instructions"
    check _ st From {} = st |> replaceWith NoHealthcheck
    check line st Healthcheck {} =
      case state st of
        NoHealthcheck -> st |> replaceWith HasHealthcheck
        HasHealthcheck -> st |> addFail CheckFailure {..}
    check _ st _ = st
{-# INLINEABLE rule #-}
