"use strict";
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");
const projectId = "ech-el-bee-fsm";
const accountId = "fsm-milesweb-runtime";
const email = accountId + "@" + projectId + ".iam.gserviceaccount.com";
const auth = require(path.join(process.env.FIREBASE_TOOLS_ROOT, "lib/auth"));
async function main() {
  const account = auth.getGlobalDefaultAccount();
  if (!account) throw Error("Firebase CLI sign-in is required.");
  const token = await auth.getAccessToken(account.tokens.refresh_token, [
    "https://www.googleapis.com/auth/cloud-platform",
    "https://www.googleapis.com/auth/firebase",
  ]);
  async function request(url, method = "GET", body) {
    const result = await fetch(url, {
      method,
      headers: {
        Authorization: "Bearer " + token.access_token,
        "Content-Type": "application/json",
      },
      body: body ? JSON.stringify(body) : undefined,
    });
    const data = await result.json();
    if (!result.ok)
      throw Error(
        "Google API rejected " +
          method +
          " with HTTP " +
          result.status +
          ": " +
          (data.error?.message || "Unknown error"),
      );
    return data;
  }
  const iam =
    "https://iam.googleapis.com/v1/projects/" + projectId + "/serviceAccounts";
  const accounts = await request(iam);
  if (!(accounts.accounts || []).some((a) => a.email === email)) {
    await request(iam, "POST", {
      accountId,
      serviceAccount: {
        displayName: "FSM MilesWeb backend",
        description:
          "Employee session verification and monitoring on the existing MilesWeb host",
      },
    });
  }
  const policyUrl =
    "https://cloudresourcemanager.googleapis.com/v1/projects/" + projectId;
  const policy = await request(policyUrl + ":getIamPolicy", "POST", {
    options: { requestedPolicyVersion: 3 },
  });
  const member = "serviceAccount:" + email;
  let changed = false;
  for (const role of ["roles/datastore.user", "roles/firebaseauth.admin"]) {
    let binding = policy.bindings.find((b) => b.role === role && !b.condition);
    if (!binding) {
      binding = { role, members: [] };
      policy.bindings.push(binding);
    }
    if (!binding.members.includes(member)) {
      binding.members.push(member);
      changed = true;
    }
  }
  if (changed) await request(policyUrl + ":setIamPolicy", "POST", { policy });
  const folder = process.env.FSM_PRIVATE_DIR;
  if (!folder || !path.isAbsolute(folder))
    throw Error("An absolute private output folder is required.");
  fs.mkdirSync(folder, { recursive: true, mode: 0o700 });
  const keyPath = path.join(folder, "service-account.json");
  if (!fs.existsSync(keyPath)) {
    const key = await request(
      iam + "/" + encodeURIComponent(email) + "/keys",
      "POST",
      {
        privateKeyType: "TYPE_GOOGLE_CREDENTIALS_FILE",
        keyAlgorithm: "KEY_ALG_RSA_2048",
      },
    );
    fs.writeFileSync(keyPath, Buffer.from(key.privateKeyData, "base64"), {
      mode: 0o600,
      flag: "wx",
    });
  }
  const key = JSON.parse(fs.readFileSync(keyPath));
  if (key.client_email !== email || key.project_id !== projectId)
    throw Error("Private credential identity mismatch.");
  const settings = path.join(folder, "runtime.json");
  if (!fs.existsSync(settings))
    fs.writeFileSync(
      settings,
      JSON.stringify(
        {
          projectId,
          serviceAccountFile: "./service-account.json",
          mailSecret: crypto.randomBytes(32).toString("hex"),
          port: 3000,
          publicBase: "https://echelbee.in/fsm-api",
          mailEndpoint: "https://echelbee.in/fsm-portal/api/support-alert.php",
        },
        null,
        2,
      ),
      { mode: 0o600, flag: "wx" },
    );
  console.log(
    "Dedicated runtime identity and private configuration are prepared. No credential values were printed.",
  );
}
main().catch((e) => {
  console.error(e.message);
  process.exitCode = 1;
});
