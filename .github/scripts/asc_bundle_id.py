"""The Bundle ID of the app in App Store Connect with this name (from the App Store Connect API, with the team key).
If there is no app with that name yet, the Bundle ID is registered (so it can be chosen in App Store Connect's
"New App" form) and the run stops with what to do.
Usage: asc_bundle_id.py "<app name>" <bundle id to register if needed>
(ASC_KEY_ID, ASC_ISSUER_ID and the key file ASC_KEY_FILE in the environment)"""
import json, os, sys, time, urllib.error, urllib.request

import jwt  # PyJWT (with cryptography for ES256)

name, wanted = sys.argv[1], sys.argv[2]
key = open(os.environ["ASC_KEY_FILE"]).read()
token = jwt.encode(
    {"iss": os.environ["ASC_ISSUER_ID"], "iat": int(time.time()), "exp": int(time.time()) + 600, "aud": "appstoreconnect-v1"},
    key, algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})


def asc(method, path, body=None):
    req = urllib.request.Request("https://api.appstoreconnect.apple.com" + path, method=method,
                                 data=json.dumps(body).encode() if body else None,
                                 headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"})
    try:
        return json.load(urllib.request.urlopen(req, timeout=60))
    except urllib.error.HTTPError as e:
        sys.exit(f"App Store Connect said {e.code}: {e.read().decode()[:400]} - check the four secrets (key id, issuer id, the .p8 text, team id).")


apps = asc("GET", "/v1/apps?limit=200&fields[apps]=name,bundleId")["data"]
for a in apps:
    if a["attributes"]["name"].strip().lower() == name.strip().lower():
        print(a["attributes"]["bundleId"])
        sys.exit(0)

# no app yet: make sure its Bundle ID exists, then say what to do
have = asc("GET", "/v1/bundleIds?limit=200&filter[identifier]=" + wanted)["data"]
if not any(b["attributes"]["identifier"] == wanted for b in have):
    asc("POST", "/v1/bundleIds", {"data": {"type": "bundleIds", "attributes": {
        "identifier": wanted, "name": name, "platform": "IOS"}}})
    print(f"Registered the Bundle ID {wanted}.", file=sys.stderr)
sys.exit(f"There is no app called '{name}' in App Store Connect yet. Make it there: Apps > + > New App, platform iOS, "
         f"name '{name}', Bundle ID '{wanted}', SKU anything (e.g. blindbookswipe), then run this again. "
         "Apps there now: " + ", ".join(f"{a['attributes']['name']} ({a['attributes']['bundleId']})" for a in apps))
