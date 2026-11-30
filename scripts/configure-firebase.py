#!/usr/bin/env python3
import base64
import os
import plistlib
from pathlib import Path

bundle = "com.wildcircuits36611.teamhub"
resources = Path(__file__).resolve().parents[1] / "Resources"
app_plist = resources / "Info.plist"
firebase_plist = resources / "GoogleService-Info.plist"
encoded = os.getenv("FTCTEAMHUB_FIREBASE_PLIST_BASE64", "")
if not encoded and not firebase_plist.exists():
    print("Firebase options unavailable. The app will display a sign-in configuration notice.")
    raise SystemExit(0)

try:
    raw = base64.b64decode("".join(encoded.split()), validate=True) if encoded else firebase_plist.read_bytes()
    options = plistlib.loads(raw)
    client = options.get("CLIENT_ID")
    scheme = options.get("REVERSED_CLIENT_ID")
    if (options["BUNDLE_ID"] != bundle
            or not all(options.get(key) for key in ("API_KEY", "PROJECT_ID", "GOOGLE_APP_ID"))):
        raise ValueError("Configuration does not match app")
    if client or scheme:
        if not client or not scheme or not client.endswith(".apps.googleusercontent.com") or ".".join(reversed(client.split("."))) != scheme:
            raise ValueError("Google callback is invalid")
except (KeyError, ValueError, TypeError, AttributeError, plistlib.InvalidFileException):
    raise SystemExit("Firebase setup needs a valid iOS plist for com.wildcircuits36611.teamhub with a matching Google callback when configured.") from None

info = plistlib.loads(app_plist.read_bytes())
url_types = [entry for entry in info.get("CFBundleURLTypes", [])
             if entry.get("CFBundleURLName") not in ("Google Sign-In", "Firebase Phone Verification")]
if client and scheme:
    info["GIDClientID"] = client
    url_types.append({"CFBundleURLName": "Google Sign-In", "CFBundleURLSchemes": [scheme]})
else:
    info.pop("GIDClientID", None)
phone_scheme = os.getenv("FTCTEAMHUB_FIREBASE_PHONE_CALLBACK_SCHEME", "")
if phone_scheme:
    import re
    if not re.fullmatch(r"[a-zA-Z][a-zA-Z0-9+.-]*", phone_scheme) or phone_scheme == scheme:
        raise SystemExit("Set the exact Encoded App ID from Firebase for the phone callback scheme.")
    url_types.append({"CFBundleURLName": "Firebase Phone Verification", "CFBundleURLSchemes": [phone_scheme]})
info["CFBundleURLTypes"] = url_types
firebase_plist.write_bytes(raw)
app_plist.write_bytes(plistlib.dumps(info, sort_keys=False))
print("Firebase bundle ID and configured callback schemes validated.")
