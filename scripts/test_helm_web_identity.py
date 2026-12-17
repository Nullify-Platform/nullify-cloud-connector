#!/usr/bin/env python3
import re
import shutil
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CHART = ROOT / "helm-charts/nullify-k8s-collector"
ROLE = "arn:aws:iam::123456789012:role/NullifyK8sCollectorRole"


class HelmWebIdentity(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not shutil.which("helm"):
            raise RuntimeError("Helm is required for the web identity suite")

    def render(self, fixture, template):
        result = subprocess.run(
            ["helm", "template", "fixture", str(CHART), "-f", str(CHART / "ci" / fixture),
             "--show-only", template],
            capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout

    def test_projected_token_platforms_exchange_it_for_the_nullify_role(self):
        for fixture, volume in (("gke.yaml", "gcp-sa-token"), ("aks.yaml", "aks-sa-token")):
            with self.subTest(fixture=fixture):
                cronjob = self.render(fixture, "templates/cronjob.yaml")
                self.assertRegex(cronjob, r'name: AWS_ROLE_ARN\s+value: "' + re.escape(ROLE) + '"')
                self.assertRegex(cronjob, r'name: AWS_WEB_IDENTITY_TOKEN_FILE\s+value: "/var/run/secrets/tokens/' + volume + '"')
                self.assertRegex(cronjob, r'volumeMounts:\s+- name: ' + volume + r'\s+mountPath: /var/run/secrets/tokens\s+readOnly: true')
                self.assertRegex(cronjob, r'volumes:\s+- name: ' + volume + r'\s+projected:\s+sources:\s+- serviceAccountToken:'
                                 r'(\s+#.*)*\s+audience: sts\.amazonaws\.com\s+expirationSeconds: 3600\s+path: ' + volume + r'\s')

    def test_aks_service_account_carries_no_eks_role_annotation(self):
        service_account = self.render("aks.yaml", "templates/serviceaccount.yaml")
        self.assertIn("name: nullify-k8s-collector-sa", service_account)
        self.assertNotIn("eks.amazonaws.com/role-arn", service_account)

    def test_eks_uses_irsa_without_a_projected_token(self):
        cronjob = self.render("eks.yaml", "templates/cronjob.yaml")
        self.assertNotIn("AWS_ROLE_ARN", cronjob)
        self.assertNotIn("AWS_WEB_IDENTITY_TOKEN_FILE", cronjob)
        self.assertNotIn("serviceAccountToken", cronjob)


if __name__ == "__main__":
    unittest.main()
