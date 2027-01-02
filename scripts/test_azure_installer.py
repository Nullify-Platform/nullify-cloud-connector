#!/usr/bin/env python3
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "azure-integration-setup/scripts"
MODULE = ROOT / "azure-integration-setup/terraform/modules/nullify-azure-integration"
SUBSCRIPTION_A = "00000000-0000-0000-0000-00000000000a"
SUBSCRIPTION_B = "00000000-0000-0000-0000-00000000000b"
GRAPH_ROLES = {"Directory.Read.All": "role-directory", "Policy.Read.All": "role-policy", "User.Read.All": "role-user"}

AZ = r'''#!/usr/bin/env python3
import json, os, pathlib, re, sys
args = sys.argv[1:]
state_path = pathlib.Path(os.environ["AZ_STATE"])
state = json.loads(state_path.read_text())
state["calls"].append(args)

def opt(name):
    return args[args.index(name) + 1] if name in args else None

def save(out=None):
    state_path.write_text(json.dumps(state))
    timeout_prefix = json.loads(os.environ.get("AZ_TIMEOUT_AFTER_CREATE", "[]"))
    if timeout_prefix and args[:len(timeout_prefix)] == timeout_prefix:
        sys.exit("request timed out after the resource was created")
    if out:
        print(out)
    sys.exit(0)

def sp_of(app_id):
    return next((sp for sp in state["sps"] if sp["appId"] == app_id), None)

failure = json.loads(os.environ.get("AZ_FAIL_PREFIX", "[]"))
if failure and args[:len(failure)] == failure and (not os.environ.get("AZ_FAIL_SCOPE") or opt("--scope") == os.environ["AZ_FAIL_SCOPE"]):
    once = os.environ.get("AZ_FAIL_ONCE")
    if not once or not state.get("failed_once"):
        state["failed_once"] = True
        state_path.write_text(json.dumps(state))
        sys.exit("Azure lookup rejected: token expired, permission denied or object not replicated")

if args[:2] == ["account", "show"]:
    if not os.environ.get("AZ_TENANT"):
        state_path.write_text(json.dumps(state))
        sys.exit("Please run az login")
    save(os.environ["AZ_TENANT"])
if args[:3] == ["ad", "app", "list"]:
    if opt("--display-name") is not None:
        matches = lambda name: name.startswith(opt("--display-name"))
    else:
        exact = re.fullmatch(r"displayName eq '((?:[^']|'')*)'", opt("--filter")).group(1).replace("''", "'")
        matches = lambda name: name == exact
    save("\n".join(a["appId"] for a in state["apps"] if matches(a["displayName"])))
if args[:3] == ["ad", "app", "create"]:
    app = {"appId": "app-%d" % (len(state["apps"]) + 1), "displayName": opt("--display-name"), "credentials": []}
    app["signInAudience"] = opt("--sign-in-audience")
    state["apps"].append(app)
    save(app["appId"])
if args[:3] == ["ad", "app", "delete"]:
    app_id = opt("--id")
    sp = sp_of(app_id)
    state["apps"] = [a for a in state["apps"] if a["appId"] != app_id]
    state["sps"] = [s for s in state["sps"] if s["appId"] != app_id]
    if sp:
        state["grants"] = [g for g in state["grants"] if g["principalId"] != sp["id"]]
    save()
if args[:4] == ["ad", "app", "federated-credential", "list"]:
    app = next(a for a in state["apps"] if a["appId"] == opt("--id"))
    save("\n".join(c["id"] for c in app["credentials"] if c["name"] == "nullify-oidc"))
if args[:3] == ["ad", "app", "federated-credential"] and args[3] in ("create", "update"):
    if os.environ.get("REPLICATION_404") and not any(call[:4] == args[:4] for call in state["calls"][:-1]):
        state_path.write_text(json.dumps(state))
        sys.exit("Resource does not exist or one of its queried reference-property objects are not present.")
    app = next(a for a in state["apps"] if a["appId"] == opt("--id"))
    body = json.loads(pathlib.Path(opt("--parameters")[1:]).read_text())
    if args[3] == "create" and any(c["name"] == body["name"] for c in app["credentials"]):
        sys.exit("Conflict: credential already exists")
    if args[3] == "update":
        app["credentials"] = [c for c in app["credentials"] if c["id"] != opt("--federated-credential-id")]
    app["credentials"].append({"id": "cred-%s" % body["name"], **body})
    save()
if args[:3] == ["ad", "sp", "list"]:
    app_id = opt("--filter").split("'")[1]
    sp = sp_of(app_id)
    save(sp["id"] if sp else "")
if args[:3] == ["ad", "sp", "create"]:
    if sp_of(opt("--id")):
        sys.exit("Conflict: service principal already exists")
    sp = {"id": "sp-" + opt("--id"), "appId": opt("--id")}
    state["sps"].append(sp)
    save(sp["id"])
if args[:3] == ["ad", "sp", "show"] and opt("--id") == "00000003-0000-0000-c000-000000000000":
    query = opt("--query")
    if query == "id":
        save("msgraph-sp")
    value = query.split("'")[1]
    save(json.loads(os.environ["GRAPH_ROLES"]).get(value, ""))
if args[:2] == ["role", "definition"]:
    definitions = state.setdefault("definitions", {})
    if args[2] == "list":
        save(json.dumps([d for d in definitions.values() if d["roleName"] == opt("--name")]))
    if args[2] == "create":
        body = json.loads(opt("--role-definition"))
        key = body["Name"]
        definitions[key] = dict(name="custom-%d" % len(definitions), roleName=body["Name"], description=body["Description"],
            roleType="CustomRole", assignableScopes=body["AssignableScopes"],
            permissions=[dict(actions=body["Actions"], notActions=[], dataActions=[], notDataActions=[])])
        save(json.dumps(definitions[key]))
    if args[2] == "delete":
        if any(r["role"] == opt("--name") for r in state["roles"]):
            sys.exit("RoleDefinitionHasAssignments")
        del definitions[opt("--name")]
        save()
if args[:3] == ["role", "assignment", "list"]:
    if "--all" in args or opt("--scope") is None:
        sys.exit("role assignment list without --scope only searches the current subscription")
    if "--assignee" in args:
        sys.exit("--assignee resolves the principal in Graph, which fails before a new service principal replicates")
    principal = re.fullmatch(r"\[\?principalId=='([^']*)'\]\.id", opt("--query")).group(1)
    found = [r for r in state["roles"] if r["principal"] == principal and r["scope"].lower() == opt("--scope").lower() and r["role"] == opt("--role")]
    save("\n".join(r["id"] for r in found))
if args[:3] == ["role", "assignment", "create"]:
    if os.environ.get("REJECT_ROLE_CREATE"):
        sys.exit("role assignment rejected")
    if any(r["principal"] == opt("--assignee-object-id") and r["scope"].lower() == opt("--scope").lower() and r["role"] == opt("--role") for r in state["roles"]):
        sys.exit("RoleAssignmentExists")
    state["roles"].append({"id": "ra-%d" % len(state["roles"]), "principal": opt("--assignee-object-id"), "role": opt("--role"), "scope": opt("--scope"), "type": opt("--assignee-principal-type")})
    save()
if args[:3] == ["role", "assignment", "delete"]:
    state["roles"] = [r for r in state["roles"] if r["id"] != opt("--ids")]
    save()
if args[:1] == ["rest"]:
    principal = opt("--uri").split("/servicePrincipals/")[1].split("/")[0]
    if opt("--method") == "GET":
        role = opt("--query").split("'")[1]
        save("\n".join(g["id"] for g in state["grants"] if g["principalId"] == principal and g["appRoleId"] == role))
    body = json.loads(opt("--body"))
    if any(g["principalId"] == body["principalId"] and g["appRoleId"] == body["appRoleId"] for g in state["grants"]):
        sys.exit("Conflict: app role assignment already exists")
    state["grants"].append({"id": "grant-%d" % len(state["grants"]), **body})
    save()
sys.exit("unsupported az call: " + repr(args))
'''


def install_settings(**overrides):
    settings = {
        "NULLIFY_CUSTOMER_NAME": "acme",
        "NULLIFY_OIDC_ISSUER_URL": "https://oidc.example.com",
        "NULLIFY_TENANT_ID": "GitHub-12345",
        "NULLIFY_MANAGEMENT_GROUP_ID": "acme-root",
    }
    settings.update(overrides)
    return {key: value for key, value in settings.items() if value is not None}


class AzureInstaller(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name)
        binary = self.directory / "az"
        binary.write_text(AZ)
        binary.chmod(0o755)
        sleeper = self.directory / "sleep"
        sleeper.write_text("#!/bin/sh\nexit 0\n")
        sleeper.chmod(0o755)
        self.state_path = self.directory / "state.json"
        self.state_path.write_text(json.dumps({"apps": [], "sps": [], "roles": [], "grants": [], "calls": []}))

    @property
    def state(self):
        return json.loads(self.state_path.read_text())

    def run_script(self, name, settings, **extra):
        environment = {
            key: value for key, value in os.environ.items() if not key.startswith("NULLIFY_")
        }
        environment.update(
            PATH=str(self.directory) + os.pathsep + os.environ["PATH"],
            AZ_STATE=str(self.state_path),
            AZ_TENANT="11111111-1111-1111-1111-111111111111",
            GRAPH_ROLES=json.dumps(GRAPH_ROLES),
            NULLIFY_CONFIRM_UNINSTALL="app-1",
        )
        environment.update(settings)
        environment.update(extra)
        return subprocess.run(
            ["bash", str(SCRIPTS / name)], env=environment, text=True, capture_output=True, timeout=30, check=False,
        )

    def writes(self):
        mutating = {"create", "update", "delete"}
        return [call for call in self.state["calls"] if mutating & set(call[:4]) or (call[:1] == ["rest"] and "POST" in call)]

    def test_settings_grants_follow_reader_scopes(self):
        settings = install_settings(NULLIFY_ENABLE_APP_SETTINGS_READ="true", NULLIFY_SCOPE="subscriptions",
                                    NULLIFY_SUBSCRIPTION_IDS=f"{SUBSCRIPTION_A},{SUBSCRIPTION_B}")
        for _ in range(2):
            result = self.run_script("install.sh", settings)
            self.assertEqual(0, result.returncode, result.stderr)
        state = self.state
        self.assertEqual(2, len(state["definitions"]))
        self.assertEqual(4, len(state["roles"]))
        for key, definition in state["definitions"].items():
            self.assertEqual(["Microsoft.Web/sites/config/list/action", "Microsoft.Web/sites/slots/config/list/action"],
                             definition["permissions"][0]["actions"])
            self.assertEqual(definition["assignableScopes"], [r["scope"] for r in state["roles"]
                             if r["role"] == key and r["principal"] == "sp-app-1"])
        state["roles"].append(dict(id="external", principal="other", scope="/subscriptions/" + SUBSCRIPTION_A, role="Reader"))
        self.state_path.write_text(json.dumps(state))
        del settings["NULLIFY_ENABLE_APP_SETTINGS_READ"]
        result = self.run_script("uninstall.sh", settings)
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertEqual({}, self.state["definitions"])
        self.assertEqual(["external"], [r["id"] for r in self.state["roles"]])

    def test_settings_role_ignores_subscription_id_case(self):
        settings = install_settings(NULLIFY_ENABLE_APP_SETTINGS_READ="true", NULLIFY_SCOPE="subscriptions")
        for subscription in (SUBSCRIPTION_A.upper(), SUBSCRIPTION_A):
            settings["NULLIFY_SUBSCRIPTION_IDS"] = subscription
            result = self.run_script("install.sh", settings)
            self.assertEqual(0, result.returncode, result.stderr)
        self.assertEqual(1, len(self.state["definitions"]))
        self.assertEqual(2, len(self.state["roles"]))
        result = self.run_script("uninstall.sh", settings)
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertEqual({}, self.state["definitions"])
        self.assertEqual([], self.state["roles"])

    def test_settings_role_drift_blocks_reuse_and_removal(self):
        settings = install_settings(NULLIFY_ENABLE_APP_SETTINGS_READ="true")
        result = self.run_script("install.sh", settings)
        self.assertEqual(0, result.returncode, result.stderr)
        state = self.state
        role = next(iter(state["definitions"].values()))
        self.assertEqual(["/providers/Microsoft.Management/managementGroups/acme-root"], role["assignableScopes"])
        role["permissions"][0]["actions"].append("*")
        self.state_path.write_text(json.dumps(state))
        for script in ("install.sh", "uninstall.sh"):
            result = self.run_script(script, settings)
            self.assertNotEqual(0, result.returncode)
            self.assertIn("Unexpected role definition", result.stderr)
            self.assertEqual(state["roles"], self.state["roles"])

    def test_management_group_install_matches_terraform_module(self):
        result = self.run_script("install.sh", install_settings())
        self.assertEqual(0, result.returncode, result.stderr)

        state = self.state
        self.assertEqual(["nullify-cloud-connector-acme"], [app["displayName"] for app in state["apps"]])
        app_id = state["apps"][0]["appId"]
        self.assertEqual([{"id": "sp-" + app_id, "appId": app_id}], state["sps"])
        credential = state["apps"][0]["credentials"]
        self.assertEqual(1, len(credential))
        self.assertEqual("nullify-oidc", credential[0]["name"])
        self.assertEqual("https://oidc.example.com", credential[0]["issuer"])
        self.assertEqual("nullify-tenant:GitHub-12345", credential[0]["subject"])
        self.assertEqual(["api://AzureADTokenExchange"], credential[0]["audiences"])
        self.assertEqual(
            [("Reader", "/providers/Microsoft.Management/managementGroups/acme-root", "ServicePrincipal")],
            [(role["role"], role["scope"], role["type"]) for role in state["roles"]],
        )
        self.assertEqual([], state["grants"])
        self.assertEqual("AzureADMyOrg", state["apps"][0]["signInAudience"])
        self.assertIn("Tenant ID:  11111111-1111-1111-1111-111111111111", result.stdout)
        self.assertIn("Client ID:  " + app_id, result.stdout)
        self.assertIn("Workload Identity Federation", result.stdout)

    def test_subscription_scope_grants_reader_on_each_subscription(self):
        settings = install_settings(
            NULLIFY_MANAGEMENT_GROUP_ID=None, NULLIFY_SCOPE="subscriptions",
            NULLIFY_SUBSCRIPTION_IDS=f"{SUBSCRIPTION_A}, {SUBSCRIPTION_B}",
        )
        result = self.run_script("install.sh", settings)
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertEqual(
            {f"/subscriptions/{SUBSCRIPTION_A}", f"/subscriptions/{SUBSCRIPTION_B}"},
            {role["scope"] for role in self.state["roles"]},
        )
        self.assertEqual({"Reader"}, {role["role"] for role in self.state["roles"]})

    def test_directory_read_grants_only_the_module_graph_permissions(self):
        result = self.run_script("install.sh", install_settings(NULLIFY_ENABLE_DIRECTORY_READ="true"))
        self.assertEqual(0, result.returncode, result.stderr)
        sp_id = self.state["sps"][0]["id"]
        self.assertEqual(
            [(sp_id, "msgraph-sp", "role-directory"), (sp_id, "msgraph-sp", "role-policy")],
            sorted((grant["principalId"], grant["resourceId"], grant["appRoleId"]) for grant in self.state["grants"]),
        )

    def test_rerun_creates_nothing_new_and_repairs_the_credential(self):
        settings = install_settings(NULLIFY_ENABLE_DIRECTORY_READ="true")
        self.assertEqual(0, self.run_script("install.sh", settings).returncode)
        first = self.state
        first_writes = len(self.writes())

        result = self.run_script("install.sh", dict(settings, NULLIFY_OIDC_ISSUER_URL="https://oidc2.example.com"))
        self.assertEqual(0, result.returncode, result.stderr)
        second = self.state
        self.assertEqual(len(first["apps"]), len(second["apps"]))
        self.assertEqual(first["sps"], second["sps"])
        self.assertEqual(first["roles"], second["roles"])
        self.assertEqual(first["grants"], second["grants"])
        self.assertEqual(["https://oidc2.example.com"], [c["issuer"] for c in second["apps"][0]["credentials"]])
        new_writes = self.writes()[first_writes:]
        self.assertEqual([["ad", "app", "federated-credential", "update"]], [call[:4] for call in new_writes])

    def test_invalid_input_fails_before_any_az_call(self):
        cases = {
            "short customer": install_settings(NULLIFY_CUSTOMER_NAME="a"),
            "http issuer": install_settings(NULLIFY_OIDC_ISSUER_URL="http://oidc.example.com"),
            "trailing slash": install_settings(NULLIFY_OIDC_ISSUER_URL="https://oidc.example.com/"),
            "prefixed tenant": install_settings(NULLIFY_TENANT_ID="nullify-tenant:GitHub-12345"),
            "missing management group": install_settings(NULLIFY_MANAGEMENT_GROUP_ID=None),
            "missing subscriptions": install_settings(NULLIFY_SCOPE="subscriptions"),
            "bad subscription": install_settings(NULLIFY_SCOPE="subscriptions", NULLIFY_SUBSCRIPTION_IDS="not-a-guid"),
            "unknown scope": install_settings(NULLIFY_SCOPE="tenant"),
            "bad directory flag": install_settings(NULLIFY_ENABLE_DIRECTORY_READ="yes"),
            "missing tenant": install_settings(NULLIFY_TENANT_ID=None),
        }
        for name, settings in cases.items():
            with self.subTest(name):
                result = self.run_script("install.sh", settings)
                self.assertNotEqual(0, result.returncode)
                self.assertEqual([], self.state["calls"])

    def test_new_application_replication_delay_is_retried(self):
        result = self.run_script("install.sh", install_settings(), REPLICATION_404="1")
        self.assertEqual(0, result.returncode, result.stderr)
        creates = [call for call in self.state["calls"] if call[:4] == ["ad", "app", "federated-credential", "create"]]
        self.assertEqual(2, len(creates))
        self.assertEqual(1, len(self.state["apps"][0]["credentials"]))

    def test_signed_out_az_stops_before_writes(self):
        result = self.run_script("install.sh", install_settings(), AZ_TENANT="")
        self.assertNotEqual(0, result.returncode)
        self.assertIn("az login", result.stderr)
        self.assertEqual([], self.writes())

    def test_failed_role_assignment_fails_the_install(self):
        result = self.run_script("install.sh", install_settings(), REJECT_ROLE_CREATE="1")
        self.assertNotEqual(0, result.returncode)
        self.assertNotIn("installed successfully", result.stdout)

    def test_uninstall_removes_install_and_is_repeatable(self):
        settings = install_settings(
            NULLIFY_MANAGEMENT_GROUP_ID=None, NULLIFY_SCOPE="subscriptions",
            NULLIFY_SUBSCRIPTION_IDS=f"{SUBSCRIPTION_A},{SUBSCRIPTION_B}", NULLIFY_ENABLE_DIRECTORY_READ="true",
        )
        self.assertEqual(0, self.run_script("install.sh", settings).returncode)

        removed = self.run_script("uninstall.sh", settings)
        self.assertEqual(0, removed.returncode, removed.stderr)
        state = self.state
        self.assertEqual(([], [], [], []), (state["apps"], state["sps"], state["roles"], state["grants"]))

        again = self.run_script("uninstall.sh", settings)
        self.assertEqual(0, again.returncode, again.stderr)
        self.assertIn("Nothing to remove", again.stdout)

    def test_uninstall_removes_management_group_assignment(self):
        self.assertEqual(0, self.run_script("install.sh", install_settings()).returncode)

        removed = self.run_script("uninstall.sh", install_settings())
        self.assertEqual(0, removed.returncode, removed.stderr)
        self.assertEqual(([], []), (self.state["apps"], self.state["roles"]))

    def test_uninstall_without_scope_fails_before_any_az_call(self):
        result = self.run_script("uninstall.sh", {"NULLIFY_CUSTOMER_NAME": "acme"})
        self.assertNotEqual(0, result.returncode)
        self.assertEqual([], self.state["calls"])

    def test_install_and_uninstall_ignore_an_app_whose_name_only_starts_the_same(self):
        other = install_settings(NULLIFY_CUSTOMER_NAME="acme-prod", NULLIFY_TENANT_ID="GitHub-99999")
        self.assertEqual(0, self.run_script("install.sh", other).returncode)
        other_app = self.state["apps"][0]
        other_roles = self.state["roles"]

        installed = self.run_script("install.sh", install_settings())
        self.assertEqual(0, installed.returncode, installed.stderr)
        self.assertEqual(
            ["nullify-cloud-connector-acme-prod", "nullify-cloud-connector-acme"],
            [app["displayName"] for app in self.state["apps"]],
        )
        self.assertEqual(other_app, self.state["apps"][0])

        removed = self.run_script("uninstall.sh", install_settings(), NULLIFY_CONFIRM_UNINSTALL="app-2")
        self.assertEqual(0, removed.returncode, removed.stderr)
        self.assertEqual([other_app], self.state["apps"])
        self.assertEqual(other_roles, self.state["roles"])

    def test_failed_delete_never_reports_success(self):
        for prefix in (["role", "assignment", "delete"], ["ad", "app", "delete"]):
            with self.subTest(prefix=prefix):
                self.assertEqual(0, self.run_script("install.sh", install_settings()).returncode)
                result = self.run_script("uninstall.sh", install_settings(), AZ_FAIL_PREFIX=json.dumps(prefix))
                self.assertNotEqual(0, result.returncode)
                self.assertNotIn("uninstalled", result.stdout)
                self.assertEqual(1, len(self.state["apps"]))

    def test_quoted_customer_name_is_an_exact_match(self):
        settings = install_settings(NULLIFY_CUSTOMER_NAME="o'reilly")
        self.assertEqual(0, self.run_script("install.sh", settings).returncode)
        self.assertEqual(0, self.run_script("install.sh", settings).returncode)
        self.assertEqual(1, len(self.state["apps"]))
        self.assertEqual(0, self.run_script("uninstall.sh", settings).returncode)
        self.assertEqual([], self.state["apps"])

    def test_failed_app_lookup_never_creates_or_reports_nothing_to_remove(self):
        for script in ("install.sh", "uninstall.sh"):
            with self.subTest(script=script):
                result = self.run_script(script, install_settings(), AZ_FAIL_PREFIX=json.dumps(["ad", "app", "list"]))
                self.assertNotEqual(0, result.returncode)
                self.assertNotIn("Nothing to remove", result.stdout)
                self.assertEqual([], self.writes())

    def test_uninstall_preflights_every_scope_before_deleting_anything(self):
        settings = install_settings(NULLIFY_SCOPE="subscriptions", NULLIFY_SUBSCRIPTION_IDS=f"{SUBSCRIPTION_A},{SUBSCRIPTION_B}")
        self.assertEqual(0, self.run_script("install.sh", settings).returncode)
        before = self.state
        writes = len(self.writes())
        result = self.run_script("uninstall.sh", settings, AZ_FAIL_PREFIX=json.dumps(["role", "assignment", "list"]), AZ_FAIL_SCOPE=f"/subscriptions/{SUBSCRIPTION_B}")
        self.assertNotEqual(0, result.returncode)
        self.assertNotIn("uninstalled", result.stdout)
        self.assertEqual(writes, len(self.writes()))
        for key in ("apps", "sps", "roles", "grants"):
            self.assertEqual(before[key], self.state[key])

    def test_signed_out_uninstall_stops_before_writes(self):
        self.assertEqual(0, self.run_script("install.sh", install_settings()).returncode)
        writes = len(self.writes())
        result = self.run_script("uninstall.sh", install_settings(), AZ_TENANT="")
        self.assertNotEqual(0, result.returncode)
        self.assertIn("az login", result.stderr)
        self.assertEqual(writes, len(self.writes()))

    def test_uninstall_requires_confirmation_even_for_a_matching_credential(self):
        self.assertEqual(0, self.run_script("install.sh", install_settings()).returncode)
        writes = len(self.writes())
        for confirmation in ("", "other-app"):
            with self.subTest(confirmation=confirmation):
                result = self.run_script("uninstall.sh", install_settings(), NULLIFY_CONFIRM_UNINSTALL=confirmation)
                self.assertNotEqual(0, result.returncode)
                self.assertIn("NULLIFY_CONFIRM_UNINSTALL=app-1", result.stderr)
                self.assertIn("terraform destroy", result.stderr)
                self.assertEqual(writes, len(self.writes()))

    def test_uninstall_refuses_an_unrelated_application(self):
        self.assertEqual(0, self.run_script("install.sh", install_settings()).returncode)
        state = self.state
        state["apps"][0]["credentials"] = []
        self.state_path.write_text(json.dumps(state))
        writes = len(self.writes())
        result = self.run_script("uninstall.sh", install_settings())
        self.assertNotEqual(0, result.returncode)
        self.assertIn("no nullify-oidc credential", result.stderr)
        self.assertEqual(writes, len(self.writes()))

    def test_failed_credential_lookup_keeps_the_application(self):
        self.assertEqual(0, self.run_script("install.sh", install_settings()).returncode)
        writes = len(self.writes())
        result = self.run_script("uninstall.sh", install_settings(), AZ_FAIL_PREFIX=json.dumps(["ad", "app", "federated-credential", "list"]))
        self.assertNotEqual(0, result.returncode)
        self.assertEqual(writes, len(self.writes()))
        self.assertEqual(1, len(self.state["apps"]))

    def test_issuer_cannot_inject_credential_json_fields(self):
        issuer = 'https://oidc.example.com/\\path\"comma,\"subject\":\"other\"'
        result = self.run_script("install.sh", install_settings(NULLIFY_OIDC_ISSUER_URL=issuer))
        self.assertEqual(0, result.returncode, result.stderr)
        credential = self.state["apps"][0]["credentials"][0]
        self.assertEqual(issuer, credential["issuer"])
        self.assertEqual("nullify-tenant:GitHub-12345", credential["subject"])
        self.assertEqual(["api://AzureADTokenExchange"], credential["audiences"])

    def test_graph_replication_404_is_retried(self):
        result = self.run_script("install.sh", install_settings(NULLIFY_ENABLE_DIRECTORY_READ="true"), AZ_FAIL_PREFIX=json.dumps(["rest", "--method", "GET"]), AZ_FAIL_ONCE="1")
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertEqual(2, len(self.state["grants"]))
        self.assertIn("retrying Azure operation", result.stderr)

    def test_create_timeout_rechecks_persisted_state_before_retrying(self):
        for prefix in (["ad", "sp", "create"], ["ad", "app", "federated-credential", "create"], ["role", "assignment", "create"], ["rest", "--method", "POST"]):
            with self.subTest(prefix=prefix):
                self.state_path.write_text(json.dumps({"apps": [], "sps": [], "roles": [], "grants": [], "calls": []}))
                result = self.run_script("install.sh", install_settings(NULLIFY_ENABLE_DIRECTORY_READ="true"), AZ_TIMEOUT_AFTER_CREATE=json.dumps(prefix))
                self.assertEqual(0, result.returncode, result.stderr)
                state = self.state
                self.assertEqual(1, len(state["sps"]))
                self.assertEqual(1, len(state["apps"][0]["credentials"]))
                self.assertEqual(1, len(state["roles"]))
                self.assertEqual(2, len(state["grants"]))

    def test_persistent_read_failures_do_not_trigger_create(self):
        for prefix, settings, forbidden in (
            (["ad", "sp", "list"], install_settings(), ["ad", "sp", "create"]),
            (["ad", "app", "federated-credential", "list"], install_settings(), ["ad", "app", "federated-credential", "create"]),
            (["role", "assignment", "list"], install_settings(), ["role", "assignment", "create"]),
            (["rest", "--method", "GET"], install_settings(NULLIFY_ENABLE_DIRECTORY_READ="true"), ["rest", "--method", "POST"]),
        ):
            with self.subTest(prefix=prefix):
                self.state_path.write_text(json.dumps({"apps": [], "sps": [], "roles": [], "grants": [], "calls": []}))
                result = self.run_script("install.sh", settings, AZ_FAIL_PREFIX=json.dumps(prefix))
                self.assertNotEqual(0, result.returncode)
                self.assertNotIn("installed successfully", result.stdout)
                self.assertFalse(any(call[:len(forbidden)] == forbidden for call in self.state["calls"]))

    def test_reduced_settings_leave_old_grants_and_print_a_warning(self):
        settings = install_settings(NULLIFY_SCOPE="subscriptions", NULLIFY_SUBSCRIPTION_IDS=f"{SUBSCRIPTION_A},{SUBSCRIPTION_B}", NULLIFY_ENABLE_DIRECTORY_READ="true")
        self.assertEqual(0, self.run_script("install.sh", settings).returncode)
        before = self.state
        reduced = dict(settings, NULLIFY_SUBSCRIPTION_IDS=SUBSCRIPTION_A, NULLIFY_ENABLE_DIRECTORY_READ="false")
        result = self.run_script("install.sh", reduced)
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertEqual(before["roles"], self.state["roles"])
        self.assertEqual(before["grants"], self.state["grants"])
        self.assertIn("only adds grants", result.stdout)
        result = self.run_script("uninstall.sh", reduced)
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertEqual([f"/subscriptions/{SUBSCRIPTION_B}"], [r["scope"] for r in self.state["roles"]])
        self.assertIn("any other scopes were not searched or removed", result.stdout)


class AzureInstallerModuleSourceGuard(unittest.TestCase):
    def test_module_permission_constants_have_not_changed(self):
        main = (MODULE / "main.tf").read_text()
        graph = (MODULE / "graph.tf").read_text()
        install = (SCRIPTS / "install.sh").read_text()

        assignments = re.findall(r'resource "azurerm_role_assignment" "([^"]+)" \{(.*?)^\}', main, re.M | re.S)
        self.assertCountEqual(
            [
                ("reader_management_group", "Reader"),
                ("reader_subscription", "Reader"),
                ("acr_pull", "AcrPull"),
            ],
            [(name, role) for name, body in assignments for role in re.findall(r'role_definition_name\s*=\s*"([^"]+)"', body)],
        )
        self.assertIn('federated_subject = "nullify-tenant:${var.nullify_tenant_id}"', main)
        self.assertIn('display_name   = "nullify-oidc"', main)
        self.assertIn('audiences = ["api://AzureADTokenExchange"]', main)
        self.assertIn('"/providers/Microsoft.Management/managementGroups/${var.management_group_id}"', main)
        self.assertIn('"/subscriptions/${each.value}"', main)
        self.assertEqual(
            {"Directory.Read.All", "Policy.Read.All"},
            set(re.findall(r'app_role_ids\["([^"]+)"\]', graph)),
        )
        self.assertIn("for permission in Directory.Read.All Policy.Read.All; do", install)


if __name__ == "__main__":
    unittest.main()
