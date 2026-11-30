module Hadolint.Rule.DL3061 (rule) where

import Hadolint.Rule
import Language.Docker.Syntax


-- | Where in the Dockerfile the rule is: only `ARG`, comments and pragmas
-- may come before the first `FROM`.
data Position = BeforeFirstFrom | AfterFirstFrom

rule :: Rule args
rule = customRule check (emptyState BeforeFirstFrom)
  where
    code = "DL3061"
    severity = DLErrorC
    message = "Invalid instruction order. Dockerfile must begin with `FROM`,\
              \ `ARG` or comment."

    check _ st (From _) = st |> replaceWith AfterFirstFrom
    check _ st (Comment _) = st
    check _ st (Pragma _) = st
    check _ st (Arg _ _) = st
    check line st _ =
      case state st of
        AfterFirstFrom -> st
        BeforeFirstFrom -> st |> addFail CheckFailure {..}
{-# INLINEABLE rule #-}
