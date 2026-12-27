#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
exec python3 - <<'PY'
import re
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path.cwd()
NS = "{urn:schemas-microsoft-com:unattend}"


def require(condition, message):
    if not condition:
        raise SystemExit("verify: " + message)


required_files = [
    ".gitattributes",
    ".github/workflows/verify.yml",
    "AGENTS.md",
    "README.md",
    "VERIFICATION.md",
    "unattend.xml",
    "user/deploy/README.md",
    "user/deploy/install-drivers.cmd",
    "user/deploy/install-drivers.ps1",
    "server/publish-iventoy.ps1",
    "scripts/disable-builtin-administrator.ps1",
]
for relative in required_files:
    require((ROOT / relative).is_file(), "missing required file: " + relative)

require(
    not (ROOT / "user/deploy/tool_files.txt").exists(),
    "obsolete manifest still exists: user/deploy/tool_files.txt",
)

xml_path = ROOT / "unattend.xml"
xml_bytes = xml_path.read_bytes()
require(xml_bytes.startswith(b"\xef\xbb\xbf"), "unattend.xml must start with UTF-8 BOM")
require(b"\r\n" in xml_bytes, "unattend.xml must use CRLF line endings")
require(
    xml_bytes.count(b"\n") == xml_bytes.count(b"\r\n"),
    "unattend.xml contains LF-only line endings",
)

try:
    xml_text = xml_bytes.decode("utf-8-sig")
    root = ET.fromstring(xml_text)
except Exception as exc:
    raise SystemExit("verify: unattend.xml is not valid UTF-8 XML: " + str(exc))

for relative in [
    "user/deploy/install-drivers.cmd",
    "user/deploy/install-drivers.ps1",
    "server/publish-iventoy.ps1",
    "scripts/disable-builtin-administrator.ps1",
]:
    data = (ROOT / relative).read_bytes()
    require(data, relative + " is empty")
    require(all(byte < 128 for byte in data), relative + " contains non-ASCII bytes")
    require(b"\r\n" in data, relative + " must use CRLF line endings")
    require(
        data.count(b"\n") == data.count(b"\r\n"),
        relative + " contains LF-only line endings",
    )

for relative in [
    "AGENTS.md",
    "README.md",
    "VERIFICATION.md",
    "user/deploy/README.md",
]:
    data = (ROOT / relative).read_bytes()
    require(not data.startswith(b"\xef\xbb\xbf"), relative + " must not have a BOM")
    require(b"\r" not in data, relative + " must use LF line endings")
    try:
        data.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise SystemExit("verify: " + relative + " is not valid UTF-8: " + str(exc))

settings = {item.get("pass"): item for item in root.findall(NS + "settings")}
require("windowsPE" in settings, "missing windowsPE settings")
require("specialize" in settings, "missing specialize settings")
require("oobeSystem" in settings, "missing oobeSystem settings")

pe_setup = [
    item
    for item in settings["windowsPE"].findall(NS + "component")
    if item.get("name") == "Microsoft-Windows-Setup"
]
require(len(pe_setup) == 1, "windowsPE must contain one Microsoft-Windows-Setup component")
pe_setup = pe_setup[0]

image_name = None
for meta in pe_setup.iter(NS + "MetaData"):
    key = meta.find(NS + "Key")
    value = meta.find(NS + "Value")
    require(key is not None and value is not None, "invalid MetaData entry")
    require(key.text != "/IMAGE/INDEX", "IMAGE/INDEX must not be used")
    if key.text == "/IMAGE/NAME":
        image_name = (value.text or "").strip()
require(image_name, "/IMAGE/NAME must be present and non-empty")

accept_eula = pe_setup.find(NS + "UserData/" + NS + "AcceptEula")
require(
    accept_eula is not None and (accept_eula.text or "").strip().lower() == "true",
    "AcceptEula=true is required",
)
product_key = pe_setup.find(NS + "UserData/" + NS + "ProductKey/" + NS + "Key")
require(
    product_key is not None and (product_key.text or "").strip(),
    "ProductKey is required",
)

disk_id = pe_setup.find(NS + "DiskConfiguration/" + NS + "Disk/" + NS + "DiskID")
install_disk_id = pe_setup.find(
    NS + "ImageInstall/" + NS + "OSImage/" + NS + "InstallTo/" + NS + "DiskID"
)
require(disk_id is not None and install_disk_id is not None, "both DiskID values are required")
require(
    disk_id.text == install_disk_id.text,
    "DiskConfiguration and InstallTo must use the same DiskID",
)
require(
    (disk_id.text or "").startswith("$$VT_WINDOWS_DISK_"),
    "DiskID must use an iVentoy disk variable",
)

deployment_components = [
    item
    for item in root.iter(NS + "component")
    if item.get("name") == "Microsoft-Windows-Deployment"
]
require(len(deployment_components) == 1, "specialize must contain Microsoft-Windows-Deployment")
deployment_paths = [
    (item.text or "") for item in deployment_components[0].iter(NS + "Path")
]
for expected in [
    "powercfg /h off",
    "powercfg /change standby-timeout-ac 0",
    "powercfg /change standby-timeout-dc 0",
]:
    require(
        any(expected in path for path in deployment_paths),
        "missing specialize command: " + expected,
    )

oobe_shell = [
    item
    for item in settings["oobeSystem"].findall(NS + "component")
    if item.get("name") == "Microsoft-Windows-Shell-Setup"
]
require(len(oobe_shell) == 1, "oobeSystem must contain one Microsoft-Windows-Shell-Setup component")
oobe_shell = oobe_shell[0]

auto_password = oobe_shell.find(NS + "AutoLogon/" + NS + "Password/" + NS + "Value")
admin_password = oobe_shell.find(
    NS + "UserAccounts/" + NS + "AdministratorPassword/" + NS + "Value"
)
require(auto_password is not None and admin_password is not None, "both password values are required")
require(
    auto_password.text == admin_password.text,
    "AutoLogon and AdministratorPassword values must match",
)

commands = [
    (item.text or "")
    for item in oobe_shell.findall(
        NS + "FirstLogonCommands/" + NS + "SynchronousCommand/" + NS + "CommandLine"
    )
]
require(len(commands) == 2, "FirstLogonCommands must contain two SynchronousCommand entries")
require(
    "--fail" in commands[0] and "install-drivers.cmd" in commands[0],
    "bootstrap download must use curl --fail",
)
require(
    "install-drivers.cmd" in commands[1] and "/user/deploy" in commands[1],
    "bootstrap launcher is incomplete",
)

edit_me_markers = re.findall(r"<!--\s*EDIT ME", xml_text)
require(len(edit_me_markers) == 3, "unattend.xml must contain exactly three EDIT ME marker comments")

print(
    "verify: OK (unattend.xml {0} bytes, {1} CRLF lines)".format(
        len(xml_bytes), xml_bytes.count(b"\r\n")
    )
)
PY
