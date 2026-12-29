#!/bin/bash
# Puts the extension from editors/vscode into VS Code or an editor built on it, so the tracker can show the exact terminal.
# usage: scripts/connect-editor.sh Cursor   (the app's name in /Applications, or its path)
# Everything after the name goes to the editor's own command, such as --extensions-dir.
set -euo pipefail
[[ $# -ge 1 ]] || { echo "usage: $0 <app, such as \"Visual Studio Code\" or Cursor>" >&2; exit 2; }

app=$1
shift
if [[ $app != */* ]]; then
  for folder in /Applications "$HOME/Applications"; do
    if [[ -d "$folder/$app.app" ]]; then app="$folder/$app.app"; break; fi
  done
fi
[[ $app == */* && -d $app ]] || { echo "Can't find $app. Give the path to its .app." >&2; exit 1; }
app=$(cd "$app" && pwd -P)
cd "$(dirname "$0")/.."
product="$app/Contents/Resources/app/product.json"
[[ $app == *.app && -f $product ]] || { echo "$app is not VS Code or built on it." >&2; exit 1; }
name=$(plutil -extract applicationName raw -o - "$product")
[[ $name =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]*$ ]] || { echo "Invalid applicationName in $product" >&2; exit 1; }
bin="$app/Contents/Resources/app/bin"
command="$bin/$name"
[[ -f $command && -x $command ]] || command="$bin/code"
[[ -f $command && -x $command && $(realpath "$command") == "$bin/"* ]] || { echo "No editor command in $bin" >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/extension"
cp editors/vscode/package.json editors/vscode/extension.js LICENSE "$work/extension/"
version=$(plutil -extract version raw -o - editors/vscode/package.json)
cat > "$work/[Content_Types].xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="json" ContentType="application/json"/><Default Extension="js" ContentType="application/javascript"/><Default Extension="vsixmanifest" ContentType="text/xml"/><Override PartName="/extension/LICENSE" ContentType="text/plain"/></Types>
XML
cat > "$work/extension.vsixmanifest" <<XML
<?xml version="1.0" encoding="utf-8"?>
<PackageManifest Version="2.0.0" xmlns="http://schemas.microsoft.com/developer/vsx-schema/2011">
  <Metadata>
    <Identity Language="en-US" Id="open-thread-tracker" Version="$version" Publisher="open-thread-tracker"/>
    <DisplayName>Open Thread Tracker</DisplayName>
    <Description xml:space="preserve">Lets the Open Thread Tracker Mac app show the terminal a Claude Code session runs in.</Description>
    <Properties>
      <Property Id="Microsoft.VisualStudio.Code.Engine" Value="$(plutil -extract engines.vscode raw -o - editors/vscode/package.json | sed 's/>/\&gt;/; s/</\&lt;/')"/>
      <Property Id="Microsoft.VisualStudio.Code.ExtensionKind" Value="ui"/>
    </Properties>
  </Metadata>
  <Installation><InstallationTarget Id="Microsoft.VisualStudio.Code"/></Installation>
  <Dependencies/>
  <Assets><Asset Type="Microsoft.VisualStudio.Code.Manifest" Path="extension/package.json" Addressable="true"/></Assets>
</PackageManifest>
XML
(cd "$work" && zip -qr tracker.vsix "[Content_Types].xml" extension.vsixmanifest extension)
"$command" "$@" --install-extension "$work/tracker.vsix" --force
echo "Reload the editor's open windows once: Developer: Reload Window."
