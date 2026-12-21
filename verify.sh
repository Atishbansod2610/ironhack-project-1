#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

pass=0
fail=0

check_file() {
    if [[ -f "$1" ]]; then
        echo "PASS: $1 exists"
        ((pass+=1))
    else
        echo "FAIL: $1 is missing"
        ((fail+=1))
    fi
}

check_exec() {
    if [[ -x "$1" ]]; then
        echo "PASS: $1 is executable"
        ((pass+=1))
    else
        echo "FAIL: $1 is not executable"
        ((fail+=1))
    fi
}

echo "=== Voting App Project Verification ==="

for file in \
    README.md \
    deploy.sh \
    terraform/backend.tf \
    terraform/providers.tf \
    terraform/network.tf \
    terraform/security.tf \
    terraform/servers.tf \
    terraform/outputs.tf \
    terraform/variables.tf \
    systemd/vote.service \
    systemd/result.service \
    systemd/worker.service \
    healthchecks/redis.sh \
    healthchecks/postgres.sh \
    .lab/handle.sh
do
    check_file "$file"
done

check_exec deploy.sh
check_exec .lab/handle.sh
check_exec healthchecks/redis.sh
check_exec healthchecks/postgres.sh

echo
echo "=== Bash syntax checks ==="

if bash -n deploy.sh; then
    echo "PASS: deploy.sh syntax"
    ((pass+=1))
else
    echo "FAIL: deploy.sh syntax"
    ((fail+=1))
fi

echo
echo "=== Terraform validation ==="

if terraform -chdir=terraform validate; then
    echo "PASS: Terraform configuration"
    ((pass+=1))
else
    echo "FAIL: Terraform configuration"
    ((fail+=1))
fi

echo
echo "=== systemd configuration checks ==="

for file in systemd/vote.service systemd/result.service systemd/worker.service; do
    if grep -q 'Restart=on-failure' "$file" &&
       grep -q 'WantedBy=multi-user.target' "$file"; then
        echo "PASS: $file restart and boot configuration"
        ((pass+=1))
    else
        echo "FAIL: $file restart or boot configuration"
        ((fail+=1))
    fi
done

echo
echo "=== Verification summary ==="
echo "Passed: $pass"
echo "Failed: $fail"

if (( fail == 0 )); then
    echo "ALL CHECKS PASSED"
    exit 0
else
    echo "VERIFICATION FAILED"
    exit 1
fi
