#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
rule=${MICROOS_TREE:-$here/../system_files}/usr/share/polkit-1/rules.d/50-microos-unixnu.rules
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
command -v node > /dev/null || { echo "FAIL: node missing" >&2; exit 1; }
cat > "$tmp/eval.js" << 'JS'
const rules = [];
const polkit = { Result: { YES: "yes", NO: "no" }, addRule: (f) => rules.push(f), log: () => {} };
new Function("polkit", require("fs").readFileSync(process.argv[2], "utf8"))(polkit);
if (rules.length !== 1) throw new Error("rules: " + rules.length);
const manage = "org.freedesktop.systemd1.manage-units";
const unit = "microos-unixnu-start.service";
const bad = [];
let yes = 0;
for (const id of [manage, "org.freedesktop.systemd1.manage-unit-files", "org.freedesktop.login1.reboot"])
  for (const user of ["micro", "deck", "root"])
    for (const verb of ["start", "stop", "restart", "set-property", undefined])
      for (const name of [unit, "microos-update.service", "microos-unixnu-start", "x" + unit, unit + "x", undefined]) {
        const action = { id, lookup: (key) => ({ verb, unit: name })[key] };
        const got = rules[0](action, { user });
        const want = id === manage && user === "micro" && verb === "start" && name === unit ? "yes" : undefined;
        if (got !== want) bad.push(`${user} ${id} ${verb} ${name}: ${got}, want ${want}`);
        if (got === "yes") yes++;
      }
if (yes !== 1) bad.push(`${yes} answers are yes, not 1`);
if (bad.length) {
  console.error(bad.join("\n"));
  process.exit(1);
}
JS
node "$tmp/eval.js" "$rule" || { echo "FAIL: ${rule##*/}" >&2; exit 1; }
echo "unixnu-rule: ok"
