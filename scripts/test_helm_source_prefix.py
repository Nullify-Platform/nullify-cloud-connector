#!/usr/bin/env python3
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CHART = ROOT / "helm-charts/nullify-k8s-collector"


class HelmSourcePrefix(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not shutil.which("helm"):
            raise RuntimeError("Helm is required for the source-prefix boundary suite")

    def render(self, prefix, fixture="eks.yaml", overrides=()):
        return subprocess.run([
            "helm", "template", "fixture", str(CHART),
            "-f", str(CHART / "ci" / fixture),
            "--set-string", "collector.s3.sourcePrefix=" + prefix,
            *overrides,
        ], capture_output=True, text=True)

    def test_issued_source_prefix_selects_the_new_writer_for_every_platform(self):
        for fixture in ("eks.yaml", "gke.yaml", "aks.yaml"):
            for prefix in ("k8s-collector-scoped/GitHub-1/", "k8s-collector-scoped/enc-4269746275636b65742d7b317d/"):
                with self.subTest(fixture=fixture, prefix=prefix):
                    result = self.render(prefix, fixture)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertRegex(result.stdout, r'name: NULLIFY_S3_SOURCE_PREFIX\s+value: "' + re.escape(prefix) + '"')
                    self.assertIn('image: "images.nullify.ai/integrations:k8s-collector-3.49.0"', result.stdout)

    def test_explicit_collector_repository_survives_upgrade(self):
        result = self.render("k8s-collector-scoped/GitHub-1/", overrides=(
            "--set-string", "collector.image.repository=public.ecr.aws/w4o2j2x4/integrations",
        ))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('image: "public.ecr.aws/w4o2j2x4/integrations:k8s-collector-3.49.0"', result.stdout)

    def test_cutover_overrides_the_previous_release_image(self):
        prefix = "k8s-collector-scoped/GitHub-1/"
        with tempfile.TemporaryDirectory() as directory:
            previous = Path(directory) / "previous-values.yaml"
            previous.write_text("collector:\n  image:\n    tag: k8s-collector-4.0.0\n")
            result = self.render(prefix, overrides=(
                "-f", str(previous),
                "--set-string", "collector.image.tag=k8s-collector-3.49.0",
            ))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertRegex(result.stdout, r'image: "[^"]+:k8s-collector-3\.49\.0"')
        self.assertRegex(result.stdout, r'NULLIFY_S3_SOURCE_PREFIX\s+value: "' + re.escape(prefix) + '"')

    def test_old_or_unbounded_roots_fail_before_any_install(self):
        for prefix in ("k8s-collector", "k8s-collector/GitHub-1/", "k8s-collector/k8s-collector/", "k8s-collector-scoped/k8s-collector/", "k8s-collector-scoped/*/", "k8s-collector-scoped/../", "k8s-collector-scoped/GitHub-1/other/"):
            with self.subTest(prefix=prefix):
                result = self.render(prefix)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("collector.s3.sourcePrefix", result.stderr)


if __name__ == "__main__":
    unittest.main()
