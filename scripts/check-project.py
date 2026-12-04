#!/usr/bin/env python3
"""Check tracked project inputs, not a substitute for an Apple SDK build."""
from pathlib import Path
import os, plistlib, re

root = Path(__file__).resolve().parents[1]
pbx = (root / "NailongMusic.xcodeproj/project.pbxproj").read_text()
refs = re.findall(r'path\s*=\s*"?(NailongMusic/[^";]+)"?\s*;\s*sourceTree\s*=\s*SOURCE_ROOT', pbx)
assert refs, "No source-root project file references found"
for rel in refs:
    assert (root / rel.strip()).exists(), f"Missing project input: {rel}"
files = sorted((root / "NailongMusic").rglob("*.swift"))
for f in files:
    rel = f.relative_to(root).as_posix()
    assert rel in pbx, f"Source missing from project: {rel}"
assert "IPHONEOS_DEPLOYMENT_TARGET = 16.0" in pbx
assert "MARKETING_VERSION = 1.0" in pbx
for path in ["NailongMusic/Info.plist", "NailongMusic/Resources/PrivacyInfo.xcprivacy"]:
    with (root / path).open("rb") as f:
        plistlib.load(f)
workflow_roots = [root]
if os.environ.get("GITHUB_WORKSPACE"):
    workflow_roots.append(Path(os.environ["GITHUB_WORKSPACE"]).resolve())
assert any((p / ".github/workflows/build-ios.yml").is_file() for p in workflow_roots), "Missing build-ios.yml"
print(f"PASS: {len(files)} Swift file references, deployment, version and plist inputs")
