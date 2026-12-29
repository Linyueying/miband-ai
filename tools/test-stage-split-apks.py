#!/usr/bin/env python3
"""Regression tests for apksigner's certificate report formats."""
import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location(
    "stage_split_apks", Path(__file__).with_name("stage-split-apks.py"))
stage = importlib.util.module_from_spec(spec)
spec.loader.exec_module(stage)

FP = "a1" * 32
OLD = f"Signer #1 certificate SHA-256 digest: {FP}"
NEW = f"V3.0 Signer: certificate SHA-256 digest: {FP}"


class SignerReportTests(unittest.TestCase):
    def test_supported_formats(self):
        for line in (OLD, NEW):
            with self.subTest(line=line):
                self.assertEqual(stage.verified_signer_fingerprint(
                    f"Verifies\nNumber of signers: 1\n{line}\n"), FP)

    def test_public_key_hash_is_not_certificate(self):
        with self.assertRaises(ValueError):
            stage.verified_signer_fingerprint(
                f"Number of signers: 1\nSigner #1 public key SHA-256 digest: {FP}\n")

    def test_ambiguous_reports_rejected(self):
        for report in (
            f"Number of signers: 2\n{OLD}",
            f"Number of signers: 1\n{OLD}\n{NEW}",
            f"Number of signers: 1\n{NEW}\nV3.1 Signer: certificate SHA-256 digest: {FP}",
            f"Number of signers: 1\nSource Stamp Signer certificate SHA-256 digest: {FP}",
            f"Number of signers: 1\nV3.2 Signer: certificate SHA-256 digest: {FP}",
            f"Number of signers: 1\nSigner #1 certificate SHA-256 digest: bad",
            OLD,
        ):
            with self.subTest(report=report), self.assertRaises(ValueError):
                stage.verified_signer_fingerprint(report)


if __name__ == "__main__":
    unittest.main()
