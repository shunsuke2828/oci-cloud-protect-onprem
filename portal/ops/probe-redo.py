"""Report newly acknowledged online REDO, using the existing mTLS collector."""
import ipaddress
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path


QUERY = """
whenever sqlerror exit failure
set pagesize 0 feedback off linesize 160
select pid||' '||thread#||' '||sequence#||' '||block#
from v$dataguard_process
where role like 'async ORL%' and action='WRITING' and thread# > 0;
exit
"""


def sample(network, port):
    sqlplus = str(Path(os.environ["ORACLE_HOME"]) / "bin/sqlplus")
    output = subprocess.check_output(
        [sqlplus, "-L", "-s", "/", "as", "sysdba"], input=QUERY, universal_newlines=True, timeout=12
    )
    progress = {}
    for line in output.splitlines():
        fields = line.split()
        if len(fields) == 4 and all(field.isdecimal() for field in fields):
            pid, thread, sequence, block = map(int, fields)
            progress[pid] = (thread, sequence, block)

    output = subprocess.check_output(
        ["ss", "-tinpH", f"( dport = :{port} )"], universal_newlines=True, timeout=5
    )
    observations = {}
    for row, stats in re.findall(r"^(ESTAB[^\n]*)\n([^\n]+)", output, re.M):
        pid = re.search(r"\bpid=(\d+)", row)
        acknowledged = re.search(r"\bbytes_acked:(\d+)", stats)
        if not (pid and acknowledged and int(pid[1]) in progress):
            continue
        _, _, _, local, peer, *_ = row.split()
        address = ipaddress.ip_address(peer.rsplit(":", 1)[0].strip("[]"))
        if address in network:
            process_id = int(pid[1])
            key = f"{process_id} {local} {peer}"
            observations[key] = (progress[process_id], int(acknowledged[1]))
    return observations


def main():
    network = ipaddress.ip_network(sys.argv[1])
    endpoint = sys.argv[2]
    certs = Path(sys.argv[3])
    port = int(sys.argv[4])
    state_file = Path(os.environ["RUNTIME_DIRECTORY"]) / "sample.json"
    now = time.monotonic()
    try:
        previous = json.loads(state_file.read_text())
        before = previous["sockets"] if 0 <= now - previous["at"] < 150 else {}
    except FileNotFoundError:
        before = {}
    current = sample(network, port)
    for key, (position, acknowledged) in current.items():
        if key not in before:
            continue
        previous_position, previous_ack = before[key]
        if (position[0] == previous_position[0] and position[1:] > tuple(previous_position[1:])
                and acknowledged - previous_ack >= 512):
            subprocess.run(
                ["curl", "-fsS", "--max-time", "9", "--cacert", str(certs / "portal-ca.crt"),
                 "--cert", str(certs / "client.crt"), "--key", str(certs / "client.key"),
                 "-X", "POST", f"{endpoint}/api/collector/redo"],
                check=True, timeout=12
            )
            print("Online REDO advanced and the Recovery Service peer acknowledged new data.")
            break
    temporary = state_file.with_suffix(".tmp")
    temporary.write_text(json.dumps({"at": now, "sockets": current}))
    temporary.replace(state_file)


if __name__ == "__main__":
    main()
