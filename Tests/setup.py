import hashlib
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
import time

resources = Path(__file__).resolve().parents[1]/"Reelholt.app/Contents/Resources"
with tempfile.TemporaryDirectory(prefix="Reelholt setup ") as folder:
    base = Path(folder)
    tools = base/"runtime"
    tools.mkdir()
    curl = base/"curl"
    curl.write_text("""#!/bin/bash
set -eu
while [[ "$1" != -o ]]; do shift; done
if [[ -f "$TEST_BASE/pause" ]]; then
    touch "$TEST_BASE/started"
    sleep 30
fi
cp "$TEST_BASE/${3##*/}" "$2"
""")
    curl.chmod(0o755)
    def run(name, cancel=False):
        proc = subprocess.Popen([resources/"setup-runner",resources/"bootstrap.sh",name,tools,"arm64",resources],
                                 env=dict(os.environ,PATH=folder+":/usr/bin:/bin",TEST_BASE=folder),
                                 stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
        if cancel:
            for _ in range(100):
                if (base/"started").exists():
                    break
                time.sleep(.03)
            assert (base/"started").exists()
            proc.stdin.close()
        proc.wait(timeout=6)
        log = proc.stdout.read().decode(errors="replace")
        proc.stdout.close()
        proc.stdin.close()
        assert not list(tools.glob(".install-*")), log
        return proc.returncode,log

    for module,archive,prefix,exe,sums,version in [
        ("node","node-v24.1.0-darwin-arm64.tar.gz","node-v24.1.0-darwin-arm64","node","SHASUMS256.txt","v24.1.0"),
        ("python","cpython-3.12.1+20260101-aarch64-apple-darwin-install_only.tar.gz","python","python3","SHA256SUMS","3.12.1")]:
        path = base/prefix/"bin"/exe
        path.parent.mkdir(parents=True)
        path.write_text("#!/bin/sh\necho "+version+"\n")
        path.chmod(0o755)
        (base/prefix/"LICENSE").touch()
        with tarfile.open(base/archive,"w:gz") as tar:
            tar.add(base/prefix,arcname=prefix)
        checksum = hashlib.sha256((base/archive).read_bytes()).hexdigest()
        (base/sums).write_text(checksum+"  "+archive+"\n")
        for _ in range(2):
            code,log = run(module)
            assert code==0,log
            assert (tools/module/"version").read_text().strip()==version
        (base/archive).write_bytes(b"damaged")
        code,log = run(module)
        assert code!=0 and "FAILED" in log,log
        assert (tools/module/"version").read_text().strip()==version
    (base/"pause").touch()
    code,log = run("node",cancel=True)
    assert code==130,(code,log)
    print("Private runtime install, replacement, checksum rollback and disconnect cleanup passed")
