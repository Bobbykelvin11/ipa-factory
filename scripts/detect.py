#!/usr/bin/env python3
"""Find the buildable iOS project inside a cloned repo.

Usage: detect.py <repo_dir> [project_path] [project_type]
Prints KEY=VALUE lines (appended to $GITHUB_OUTPUT by the workflow):
  type       flutter | flutterNoIOS | reactNative | expo | xcodegen | xcodeWorkspace | xcodeProject | swiftPlaygroundsApp
  workdir    directory to run the build in (relative to repo root, "." for root)
  container  .xcworkspace / .xcodeproj path relative to workdir (Xcode types only; may be filled after deps)
"""
import json, os, sys

IGNORED = {"Pods", "node_modules", "Carthage", ".build", ".git", "build", "DerivedData", "vendor", "third_party",
           "ThirdParty", "external", "External", "deps", "Example", "Examples", "example", "examples", "Demo",
           "demo", "Sample", "Samples", "Tests", "fastlane", ".github", ".symlinks"}
MAX_DEPTH = 5
RANK = {"flutter": 0, "reactNative": 1, "xcodegen": 2, "xcodeWorkspace": 3, "xcodeProject": 4,
        "swiftPlaygroundsApp": 5, "expo": 6, "flutterNoIOS": 7}


def read(p):
    try:
        with open(p, encoding="utf-8", errors="ignore") as f:
            return f.read()
    except OSError:
        return ""


def pkg_kind(path):
    try:
        data = json.loads(read(path) or "{}")
    except ValueError:
        return False, False
    deps = {}
    for k in ("dependencies", "devDependencies", "peerDependencies"):
        deps.update(data.get(k) or {})
    return "react-native" in deps, "expo" in deps


def ios_project(path):
    text = read(os.path.join(path, "project.pbxproj"))
    if "iphoneos" in text or "IPHONEOS_DEPLOYMENT_TARGET" in text or "TARGETED_DEVICE_FAMILY" in text:
        return True
    if "SDKROOT = macosx" in text or "SDKROOT = appletvos" in text or "SDKROOT = watchos" in text:
        return False
    return True


def has_any(root, suffixes):
    for d, dirs, files in os.walk(root):
        dirs[:] = [x for x in dirs if x not in IGNORED]
        if any(f.endswith(suffixes) for f in files):
            return True
    return False


def detect(root):
    found = []
    has_code = has_any(root, (".swift", ".m", ".mm"))
    for d, dirs, files in os.walk(root):
        rel = os.path.relpath(d, root)
        depth = 0 if rel == "." else rel.count(os.sep) + 1
        if depth > MAX_DEPTH:
            dirs[:] = []
            continue
        # look inside bundles, but don't descend into them
        for x in list(dirs):
            full = os.path.join(rel, x) if rel != "." else x
            if x.endswith(".xcworkspace"):
                if ".xcodeproj" not in full:
                    found.append(("xcodeWorkspace", rel, x, depth))
            elif x.endswith(".xcodeproj"):
                if ios_project(os.path.join(d, x)):
                    found.append(("xcodeProject", rel, x, depth))
            elif x.endswith(".swiftpm") and os.path.exists(os.path.join(d, x, "Package.swift")):
                found.append(("swiftPlaygroundsApp", full, "", depth))
        dirs[:] = [x for x in dirs if x not in IGNORED and not x.endswith((".xcodeproj", ".xcworkspace", ".swiftpm", ".xcassets", ".app"))]

        if "pubspec.yaml" in files and os.path.exists(os.path.join(d, "lib", "main.dart")):
            t = "flutter" if os.path.isdir(os.path.join(d, "ios")) else "flutterNoIOS"
            found.append((t, rel, "", depth))
        if "package.json" in files:
            rn, expo = pkg_kind(os.path.join(d, "package.json"))
            ios = os.path.join(d, "ios")
            if os.path.isdir(ios) and (rn or expo):
                found.append(("reactNative", rel, "", depth))
            elif expo:
                found.append(("expo", rel, "", depth))
        if ("project.yml" in files or "project.yaml" in files) and has_code:
            found.append(("xcodegen", rel, "", depth))

    owners = [f[1] for f in found if f[0] in ("flutter", "reactNative")]
    def inside_owner(f):
        return f[0] in ("xcodeWorkspace", "xcodeProject") and any(
            f[1] == os.path.join(o, "ios") or f[1].startswith(os.path.join(o, "ios") + os.sep) or (o == "." and (f[1] == "ios" or f[1].startswith("ios" + os.sep)))
            for o in owners)
    found = [f for f in found if not inside_owner(f)]
    gen = {f[1] for f in found if f[0] == "xcodegen"}
    ws_dirs = {f[1] for f in found if f[0] == "xcodeWorkspace"}
    found = [f for f in found if not (f[0] in ("xcodeProject", "xcodeWorkspace") and f[1] in gen)]
    found = [f for f in found if not (f[0] == "xcodeProject" and f[1] in ws_dirs)]
    found.sort(key=lambda f: (RANK[f[0]] + 3 * f[3], f[1]))
    return found


def main():
    root = sys.argv[1]
    want_path = (sys.argv[2] if len(sys.argv) > 2 else "").strip().strip("/")
    want_type = (sys.argv[3] if len(sys.argv) > 3 else "").strip()
    if want_path:
        p = os.path.join(root, want_path)
        if not os.path.exists(p):
            print(f"error=project_path '{want_path}' does not exist in the repo")
            sys.exit(2)
        if want_path.endswith((".xcworkspace", ".xcodeproj")):
            t = want_type or ("xcodeWorkspace" if want_path.endswith(".xcworkspace") else "xcodeProject")
            print(f"type={t}\nworkdir={os.path.dirname(want_path) or '.'}\ncontainer={os.path.basename(want_path)}")
            return
        # a directory: detect inside it
        sub = detect(p)
        if want_type:
            sub = [f for f in sub if f[0] == want_type] or sub
        if not sub and want_type:
            print(f"type={want_type}\nworkdir={want_path}\ncontainer=")
            return
        found = [(t, os.path.normpath(os.path.join(want_path, r)), c, dp) for t, r, c, dp in sub]
    else:
        found = detect(root)
        if want_type:
            found = [f for f in found if f[0] == want_type] or found
    if not found:
        print("error=No iOS project found (no Flutter/React Native app, project.yml, .xcworkspace, .xcodeproj or .swiftpm). Native Android apps can't be built for iPhone.")
        sys.exit(3)
    t, rel, container, _ = found[0]
    print(f"type={t}\nworkdir={rel}\ncontainer={container}")
    others = "; ".join(f"{a}:{b}/{c}" for a, b, c, _ in found[1:6])
    if others:
        print(f"others={others}")


if __name__ == "__main__":
    main()
