-- | Findings: the failures that hadolint actually reports.
--
-- A rule emits 'CheckFailure's, whose 'DLSeverity' can be 'DLIgnoreC' ("this
-- rule is switched off unless configured otherwise"). What is handed to the
-- formatters and what decides the exit code are 'Finding's: the failures that
-- are left once the severity overrides and the ignore list were applied.
-- Their 'Severity' has no "ignore" value, so a formatter can not be handed a
-- failure that should not have been reported and needs no case for it.
module Hadolint.Finding
  ( Finding (..),
    Findings,
    SortedFindings,
    sortByLine,
    inLineOrder,
    Severity (..),
    fromCheckFailure,
    fromDLSeverity,
    toDLSeverity,
  )
where

import Data.Sequence (Seq)
import qualified Data.Sequence as Seq
import Data.Text (Text)
import Hadolint.Rule (CheckFailure (CheckFailure), DLSeverity (..), RuleCode)
import Language.Docker.Syntax (Linenumber)

-- | The severity of a reported finding. The constructors are in the same
-- order as the corresponding ones of 'DLSeverity'.
data Severity
  = SevError
  | SevWarning
  | SevInfo
  | SevStyle
  deriving (Eq, Ord, Show)

data Finding = Finding
  { code :: RuleCode,
    severity :: Severity,
    message :: Text,
    line :: Linenumber
  }
  deriving (Show, Eq)

-- | Like the instance for 'CheckFailure': findings are ordered by line only.
instance Ord Finding where
  a `compare` b = line a `compare` line b

type Findings = Seq Finding

-- | Findings in ascending line order, which is the order they are reported
-- in. The constructor is not exported: 'sortByLine' is the only way to get
-- one.
newtype SortedFindings = SortedFindings Findings

sortByLine :: Findings -> SortedFindings
sortByLine = SortedFindings . Seq.unstableSort

inLineOrder :: SortedFindings -> Findings
inLineOrder (SortedFindings findings) = findings

-- | 'Nothing' for 'DLIgnoreC', which is not a severity something can be
-- reported with.
fromDLSeverity :: DLSeverity -> Maybe Severity
fromDLSeverity DLErrorC = Just SevError
fromDLSeverity DLWarningC = Just SevWarning
fromDLSeverity DLInfoC = Just SevInfo
fromDLSeverity DLStyleC = Just SevStyle
fromDLSeverity DLIgnoreC = Nothing

-- | For comparing the severity of a finding with a threshold.
toDLSeverity :: Severity -> DLSeverity
toDLSeverity SevError = DLErrorC
toDLSeverity SevWarning = DLWarningC
toDLSeverity SevInfo = DLInfoC
toDLSeverity SevStyle = DLStyleC

-- | The only way to turn what a rule emitted into something reportable:
-- a failure with severity 'DLIgnoreC' is not a finding.
fromCheckFailure :: CheckFailure -> Maybe Finding
fromCheckFailure (CheckFailure c s m l) =
  (\sev -> Finding c sev m l) <$> fromDLSeverity s
