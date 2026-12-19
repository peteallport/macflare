#!/usr/bin/env python3
"""Restore the Xcode 16 project metadata needed by Swift CodeQL. Created by Peter C. Allport."""
import json
from pathlib import Path
import re
import subprocess
import sys


def parse(data):
    return json.loads(subprocess.check_output(
        ['plutil', '-convert', 'json', '-o', '-', '--', '-'], input=data.encode()))


def convert(source):
    # Xcode 27 writes version 110 even when exporting the older PBX syntax.
    expected = parse(source)
    objects = expected['objects']
    root = objects[expected['rootObject']]
    if (expected['objectVersion'], root['preferredProjectObjectVersion'], expected.get('validationLevel')) != ('110', '110', '1'):
        raise SystemExit('Unexpected Xcode export. Review the CodeQL compatibility conversion.')

    expected['objectVersion'] = root['preferredProjectObjectVersion'] = '77'
    del expected['validationLevel']
    text = re.sub(r'(?m)^(\s*(?:objectVersion|preferredProjectObjectVersion) = )110;$', r'\g<1>77;', source)
    text = re.sub(r'(?m)^\s*validationLevel = 1;$', '', text)
    # The old reader expects explicit phase defaults. Preserve any nondefault
    # behavior by failing if Xcode changes its output instead of guessing.
    phases = {'PBXSourcesBuildPhase', 'PBXResourcesBuildPhase', 'PBXFrameworksBuildPhase', 'PBXShellScriptBuildPhase'}
    for item in objects.values():
        if item['isa'] in phases:
            if 'buildActionMask' in item or 'runOnlyForDeploymentPostprocessing' in item:
                raise SystemExit('Explicit phase settings require compatibility review.')
            item.update(buildActionMask='2147483647', runOnlyForDeploymentPostprocessing='0')
        if item['isa'] == 'PBXShellScriptBuildPhase':
            # Xcode 27 exports script lines as an array and omits the empty files list.
            # Only the single-line form can be unwrapped without guessing line endings.
            script = item.get('shellScript')
            if not isinstance(script, list) or len(script) != 1 or 'files' in item:
                raise SystemExit('Unexpected script phase. Review the CodeQL compatibility conversion.')
            item.update(files=[], shellScript=script[0])
    text = re.sub(r'(?m)^\t{3}isa = PBX(?:Sources|Resources|Frameworks|ShellScript)BuildPhase;$',
                  r'\g<0>\n\t\t\tbuildActionMask = 2147483647;\n\t\t\trunOnlyForDeploymentPostprocessing = 0;', text)
    text = re.sub(r'(?m)^\t{3}shellScript = \(\n\t{4}(.+),\n\t{3}\);$',
                  r'\t\t\tfiles = ();\n\t\t\tshellScript = \1;', text)
    if parse(text) != expected:
        raise SystemExit('Unexpected change to the CodeQL project graph.')
    return text


if __name__ == '__main__':
    Path(sys.argv[2]).write_text(convert(Path(sys.argv[1]).read_text()))
