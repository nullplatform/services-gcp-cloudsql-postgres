#!/usr/bin/env node
// Renovate bumps ARG TOFU_VERSION and knows nothing about the two checksums pinned next to
// it, so every tofu PR failed the build on `sha256sum -c`. Renovate runs this as a
// postUpgradeTask: it rewrites TOFU_SHA256_AMD64/ARM64 from the release's SHA256SUMS, in
// the same commit as the version. The pins still do their job afterwards: a tarball that
// changes after this PR was reviewed fails the build.
const fs = require('fs');

const file = process.argv[2] || 'Dockerfile';
const text = fs.readFileSync(file, 'utf8');

const version = (text.match(/^ARG TOFU_VERSION=v?([0-9][0-9.]*)$/m) || [])[1];
if (!version) {
  console.error(`${file}: no ARG TOFU_VERSION=<version> line`);
  process.exit(1);
}

const url = `https://github.com/opentofu/opentofu/releases/download/v${version}/tofu_${version}_SHA256SUMS`;

(async () => {
  const res = await fetch(url);
  if (!res.ok) throw new Error(`${url}: HTTP ${res.status}`);
  const sums = await res.text();

  let out = text;
  for (const arch of ['amd64', 'arm64']) {
    const asset = `tofu_${version}_linux_${arch}.tar.gz`;
    const line = sums.split('\n').find((l) => l.trim().endsWith(`  ${asset}`));
    const sha = line && line.trim().split(/\s+/)[0];
    if (!sha || !/^[0-9a-f]{64}$/.test(sha)) throw new Error(`${asset}: no checksum in ${url}`);

    const pin = new RegExp(`^(ARG TOFU_SHA256_${arch.toUpperCase()}=)[0-9a-f]{64}$`, 'm');
    if (!pin.test(out)) throw new Error(`${file}: no ARG TOFU_SHA256_${arch.toUpperCase()}=<sha256> line`);
    out = out.replace(pin, `$1${sha}`);
  }

  if (out !== text) fs.writeFileSync(file, out);
  console.log(`${file}: tofu ${version} checksums ${out === text ? 'already current' : 'updated'}`);
})().catch((err) => {
  console.error(err.message);
  process.exit(1);
});
