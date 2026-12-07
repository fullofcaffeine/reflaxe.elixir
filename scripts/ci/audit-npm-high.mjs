#!/usr/bin/env node

import { readFileSync } from "node:fs";
import { spawnSync } from "node:child_process";

// Temporary, exact exception for dev-only bundled tar@7.5.22 advisories inside
// npm@11.21.2 (pulled solely via semantic-release -> @semantic-release/npm,
// which release.config.js never loads). Upstream npm@11.21.3 still bundles
// tar@7.5.22 and 22 of the 23 fixes live only in breaking major tar@8.x, which
// npm/pacote do not yet support. Every field, including dev/inBundle lockfile
// flags and the expiry date, must still match or the gate fails. Tracked in
// haxe.elixir.codex-4oph; see docs/10-contributing/DEPENDENCY_MAINTENANCE.md.
const ACKNOWLEDGEMENTS = Object.freeze([
  {
    dependency: "tar",
    trackingIssue: "haxe.elixir.codex-4oph",
    // Expires at 2026-12-31 00:00 UTC (today < reviewBy).
    reviewBy: "2026-12-31",
    nodes: {
      "node_modules/npm/node_modules/tar": {
        version: "7.5.22",
        dev: true,
        inBundle: true,
      },
    },
    advisories: [
      {
        source: 1251052,
        url: "https://github.com/advisories/GHSA-25mm-r35j-6hgm",
        severity: "high",
        range: ">=7.5.22 <8.0.0",
      },
      {
        source: 1251100,
        url: "https://github.com/advisories/GHSA-mhqm-9wj8-w7r4",
        severity: "high",
        range: "<8.0.0",
      },
      {
        source: 1251101,
        url: "https://github.com/advisories/GHSA-jmj2-9c5q-vw73",
        severity: "high",
        range: ">=7.5.5 <8.0.0",
      },
      {
        source: 1251102,
        url: "https://github.com/advisories/GHSA-hqgx-p3r3-2cfg",
        severity: "high",
        range: "<8.0.0",
      },
      {
        source: 1251103,
        url: "https://github.com/advisories/GHSA-gvrf-jx37-rjv5",
        severity: "high",
        range: "<8.0.0",
      },
      {
        source: 1251104,
        url: "https://github.com/advisories/GHSA-6wwr-g865-f46r",
        severity: "high",
        range: ">=7.5.22 <8.0.0",
      },
      {
        source: 1251105,
        url: "https://github.com/advisories/GHSA-4pf9-5fpx-xmr6",
        severity: "high",
        range: ">=7.5.5 <8.0.0",
      },
      {
        source: 1251106,
        url: "https://github.com/advisories/GHSA-3wwj-8j6r-q339",
        severity: "high",
        range: ">=7.5.5 <8.0.0",
      },
      {
        source: 1251107,
        url: "https://github.com/advisories/GHSA-98v3-7xjr-fg83",
        severity: "high",
        range: ">=7.5.22 <8.0.0",
      },
      {
        source: 1251110,
        url: "https://github.com/advisories/GHSA-wpwg-r92p-fjjh",
        severity: "high",
        range: "<8.0.0",
      },
      {
        source: 1251111,
        url: "https://github.com/advisories/GHSA-rgjp-p5j7-w36x",
        severity: "high",
        range: ">=7.5.0 <8.0.0",
      },
      {
        source: 1251112,
        url: "https://github.com/advisories/GHSA-qv2w-fc3h-pm27",
        severity: "high",
        range: "<8.0.0",
      },
      {
        source: 1251113,
        url: "https://github.com/advisories/GHSA-p96f-8xj2-g85p",
        severity: "moderate",
        range: ">=7.0.0 <8.0.0",
      },
      {
        source: 1251114,
        url: "https://github.com/advisories/GHSA-mpg7-vg3p-wc3m",
        severity: "high",
        range: "<8.0.0",
      },
      {
        source: 1251115,
        url: "https://github.com/advisories/GHSA-ffhw-4r4q-5cwv",
        severity: "high",
        range: "<8.0.0",
      },
      {
        source: 1251116,
        url: "https://github.com/advisories/GHSA-7c32-79xj-j3jp",
        severity: "high",
        range: "<8.0.2",
      },
      {
        source: 1251117,
        url: "https://github.com/advisories/GHSA-72fp-85cc-g945",
        severity: "high",
        range: ">=7.5.22 <8.0.0",
      },
      {
        source: 1251118,
        url: "https://github.com/advisories/GHSA-ph3c-p786-j4rp",
        severity: "high",
        range: ">=7.0.0 <7.5.24",
      },
      {
        source: 1251319,
        url: "https://github.com/advisories/GHSA-xm6h-2993-3ch9",
        severity: "high",
        range: "<8.0.0",
      },
      {
        source: 1251320,
        url: "https://github.com/advisories/GHSA-9hmx-4f52-v64x",
        severity: "high",
        range: "<8.0.0",
      },
      {
        source: 1251643,
        url: "https://github.com/advisories/GHSA-9239-v992-p74f",
        severity: "high",
        range: "<8.0.0",
      },
      {
        source: 1251785,
        url: "https://github.com/advisories/GHSA-5qxq-cgm8-6j7r",
        severity: "high",
        range: "<8.0.0",
      },
      {
        source: 1251786,
        url: "https://github.com/advisories/GHSA-343g-5v7x-x325",
        severity: "high",
        range: "<8.0.0",
      },
    ],
  },
]);

const NON_BLOCKING_SEVERITIES = new Set(["info", "low", "moderate"]);
const AUDIT_ATTEMPTS = 3;
const AUDIT_TIMEOUT_MS = 60_000;
const RETRY_DELAY_MS = 2_000;
const retryWait = new Int32Array(new SharedArrayBuffer(4));

const isBlockingSeverity = (severity) =>
  typeof severity !== "string" || !NON_BLOCKING_SEVERITIES.has(severity);

function blockingVulnerabilities(vulnerabilities) {
  return Object.entries(vulnerabilities).filter(
    ([, vulnerability]) =>
      typeof vulnerability !== "object" ||
      vulnerability === null ||
      isBlockingSeverity(vulnerability.severity),
  );
}

function matchesAcknowledgement(
  name,
  vulnerability,
  acknowledgement,
  packageLock,
  today,
) {
  if (typeof vulnerability !== "object" || vulnerability === null) {
    return false;
  }

  const via = Array.isArray(vulnerability.via) ? vulnerability.via : [];
  const advisoryMatches =
    via.length === acknowledgement.advisories.length &&
    acknowledgement.advisories.every((expected) =>
      via.some(
        (advisory) =>
          typeof advisory === "object" &&
          advisory !== null &&
          advisory.source === expected.source &&
          advisory.url === expected.url &&
          advisory.name === acknowledgement.dependency &&
          advisory.dependency === acknowledgement.dependency &&
          advisory.severity === expected.severity &&
          advisory.range === expected.range,
      ),
    );

  const packages = packageLock?.packages;
  const expectedNodes = Object.keys(acknowledgement.nodes).sort();
  const nodes = Array.isArray(vulnerability.nodes)
    ? [...vulnerability.nodes].sort()
    : [];
  const nodesMatch =
    typeof packages === "object" &&
    packages !== null &&
    nodes.length === expectedNodes.length &&
    nodes.every((node, index) => {
      if (node !== expectedNodes[index] || !Object.hasOwn(packages, node)) {
        return false;
      }
      const locked = packages[node];
      const expected = acknowledgement.nodes[node];
      return (
        typeof locked === "object" &&
        locked !== null &&
        locked.version === expected.version &&
        locked.dev === expected.dev &&
        locked.inBundle === expected.inBundle
      );
    });

  return (
    today < acknowledgement.reviewBy &&
    name === acknowledgement.dependency &&
    vulnerability.severity === "high" &&
    advisoryMatches &&
    nodesMatch
  );
}

export function evaluateAudit(
  audit,
  packageLock,
  today = new Date().toISOString().slice(0, 10),
) {
  if (typeof today !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(today)) {
    throw new Error(`invalid audit review date: ${String(today)}`);
  }
  if (typeof audit !== "object" || audit === null) {
    throw new Error("npm audit returned a non-object payload");
  }
  if (typeof packageLock !== "object" || packageLock === null) {
    throw new Error("package-lock.json payload is missing or invalid");
  }
  if (audit.error) {
    throw new Error(
      `npm audit failed operationally: ${JSON.stringify(audit.error)}`,
    );
  }

  const vulnerabilities = audit.vulnerabilities ?? {};
  if (
    typeof vulnerabilities !== "object" ||
    vulnerabilities === null ||
    Array.isArray(vulnerabilities)
  ) {
    throw new Error("npm audit vulnerabilities payload is malformed");
  }

  const blocking = blockingVulnerabilities(vulnerabilities);
  const acknowledged = blocking.filter(([name, vulnerability]) =>
    ACKNOWLEDGEMENTS.some((acknowledgement) =>
      matchesAcknowledgement(
        name,
        vulnerability,
        acknowledgement,
        packageLock,
        today,
      ),
    ),
  );
  const acknowledgedNames = new Set(acknowledged.map(([name]) => name));

  // A parent package inherits severity from its dependencies. It is covered
  // only when it is itself a high-severity entry and every blocking cause it
  // reports resolves to an acknowledged package; its own moderate/low/info
  // advisories do not block the gate, while missing/unknown/critical
  // severities or prototype keys always block.
  const coveredByAcknowledgement = (name, seen = new Set()) => {
    if (acknowledgedNames.has(name)) return true;
    if (seen.has(name) || !Object.hasOwn(vulnerabilities, name)) return false;

    const vulnerability = vulnerabilities[name];
    if (
      typeof vulnerability !== "object" ||
      vulnerability === null ||
      vulnerability.severity !== "high"
    ) {
      return false;
    }

    seen.add(name);
    const via = vulnerability.via;
    if (!Array.isArray(via) || via.length === 0) return false;

    const blockingCauses = via.filter((cause) => {
      if (typeof cause === "string") {
        if (!Object.hasOwn(vulnerabilities, cause)) return true;
        const child = vulnerabilities[cause];
        return (
          typeof child !== "object" ||
          child === null ||
          isBlockingSeverity(child.severity)
        );
      }
      return (
        typeof cause !== "object" ||
        cause === null ||
        isBlockingSeverity(cause.severity)
      );
    });

    return (
      blockingCauses.length > 0 &&
      blockingCauses.every(
        (cause) =>
          typeof cause === "string" &&
          coveredByAcknowledgement(cause, new Set(seen)),
      )
    );
  };

  const unexpected = blocking.filter(
    ([name]) => !coveredByAcknowledgement(name),
  );

  if (unexpected.length > 0) {
    throw new Error(
      `unacknowledged high/critical npm advisories: ${unexpected.map(([name]) => name).join(", ")}`,
    );
  }
  if (acknowledged.length !== ACKNOWLEDGEMENTS.length) {
    throw new Error(
      "a temporary npm advisory acknowledgement is stale; update or remove the exact exception",
    );
  }

  return {
    acknowledged: acknowledged.map(([name]) => name),
    covered: blocking.length,
    reviewBy: ACKNOWLEDGEMENTS.map(({ reviewBy }) => reviewBy).sort()[0],
  };
}

function fixture() {
  const vulnerabilities = {};
  const packages = {};

  for (const acknowledgement of ACKNOWLEDGEMENTS) {
    vulnerabilities[acknowledgement.dependency] = {
      severity: "high",
      via: acknowledgement.advisories.map((advisory) => ({
        ...advisory,
        name: acknowledgement.dependency,
        dependency: acknowledgement.dependency,
      })),
      nodes: Object.keys(acknowledgement.nodes),
    };
    for (const [node, expected] of Object.entries(acknowledgement.nodes)) {
      packages[node] = { ...expected };
    }
  }

  return {
    audit: { vulnerabilities },
    packageLock: { packages },
  };
}

function expectFailure(label, operation) {
  try {
    operation();
  } catch {
    return;
  }
  throw new Error(`self-test expected failure: ${label}`);
}

function selfTest() {
  const today = "2026-12-01";
  const valid = fixture();
  evaluateAudit(valid.audit, valid.packageLock, today);
  evaluateAudit(valid.audit, valid.packageLock, "2026-12-30");

  expectFailure("operational error", () =>
    evaluateAudit(
      { error: { code: "EAUDIT", summary: "audit service unavailable" } },
      valid.packageLock,
      today,
    ),
  );

  // The current npm audit chain: npm inherits high solely from bundled tar
  // while carrying unrelated moderate advisories that must not block or hide it.
  const chained = structuredClone(valid);
  Object.assign(chained.audit.vulnerabilities, {
    minimatch: {
      severity: "moderate",
      via: [{ source: 1244623, name: "minimatch", severity: "moderate" }],
    },
    pacote: { severity: "moderate", via: ["minimatch"] },
    npm: { severity: "high", via: ["minimatch", "pacote", "tar"] },
    "@semantic-release/npm": { severity: "moderate", via: ["npm"] },
  });
  evaluateAudit(chained.audit, chained.packageLock, today);

  const highOnParent = structuredClone(chained);
  highOnParent.audit.vulnerabilities.npm.via.push({
    source: 9999999,
    name: "npm",
    severity: "high",
  });
  expectFailure("own high advisory on a chained parent", () =>
    evaluateAudit(highOnParent.audit, highOnParent.packageLock, today),
  );

  const otherHighChild = structuredClone(chained);
  otherHighChild.audit.vulnerabilities.minimatch.severity = "high";
  otherHighChild.audit.vulnerabilities.minimatch.via[0].severity = "high";
  expectFailure("another high advisory in the same chain", () =>
    evaluateAudit(otherHighChild.audit, otherHighChild.packageLock, today),
  );

  const missingAdvisorySeverity = structuredClone(chained);
  missingAdvisorySeverity.audit.vulnerabilities.npm.via.push({
    source: 9999998,
    name: "npm",
  });
  expectFailure("advisory object with missing severity on high parent", () =>
    evaluateAudit(
      missingAdvisorySeverity.audit,
      missingAdvisorySeverity.packageLock,
      today,
    ),
  );

  const missingChildSeverity = structuredClone(chained);
  missingChildSeverity.audit.vulnerabilities.minimatch = {
    via: [{ source: 1244623, name: "minimatch", severity: "moderate" }],
  };
  expectFailure("child entry with missing severity", () =>
    evaluateAudit(
      missingChildSeverity.audit,
      missingChildSeverity.packageLock,
      today,
    ),
  );

  const prototypeCause = structuredClone(chained);
  prototypeCause.audit.vulnerabilities.npm.via.push("constructor");
  expectFailure("prototype property name as missing cause", () =>
    evaluateAudit(prototypeCause.audit, prototypeCause.packageLock, today),
  );

  const criticalParent = structuredClone(chained);
  criticalParent.audit.vulnerabilities.npm.severity = "critical";
  expectFailure("critical parent whose only high cause is acknowledged", () =>
    evaluateAudit(criticalParent.audit, criticalParent.packageLock, today),
  );

  const extra = structuredClone(valid);
  extra.audit.vulnerabilities.other = {
    severity: "critical",
    via: [{ source: 1, name: "other", severity: "critical" }],
  };
  expectFailure("additional critical advisory", () =>
    evaluateAudit(extra.audit, extra.packageLock, today),
  );

  const additionalAdvisory = structuredClone(valid);
  additionalAdvisory.audit.vulnerabilities.tar.via.push({
    source: 9999999,
    url: "https://github.com/advisories/GHSA-other-advisory",
    name: "tar",
    dependency: "tar",
    severity: "high",
    range: "*",
  });
  expectFailure("additional advisory on acknowledged package", () =>
    evaluateAudit(
      additionalAdvisory.audit,
      additionalAdvisory.packageLock,
      today,
    ),
  );

  const extraNode = structuredClone(valid);
  extraNode.audit.vulnerabilities.tar.nodes.push("node_modules/tar");
  extraNode.packageLock.packages["node_modules/tar"] = {
    version: "7.5.22",
    dev: true,
    inBundle: true,
  };
  expectFailure("additional tar node path", () =>
    evaluateAudit(extraNode.audit, extraNode.packageLock, today),
  );

  const upgraded = structuredClone(valid);
  upgraded.packageLock.packages["node_modules/npm/node_modules/tar"].version =
    "7.5.23";
  expectFailure("changed locked version", () =>
    evaluateAudit(upgraded.audit, upgraded.packageLock, today),
  );

  const prodConsumer = structuredClone(valid);
  delete prodConsumer.packageLock.packages["node_modules/npm/node_modules/tar"]
    .dev;
  expectFailure("acknowledged lock entry reused by production dependency", () =>
    evaluateAudit(prodConsumer.audit, prodConsumer.packageLock, today),
  );

  const unbundled = structuredClone(valid);
  unbundled.packageLock.packages["node_modules/npm/node_modules/tar"].inBundle =
    false;
  expectFailure("acknowledged lock entry no longer bundled inside npm", () =>
    evaluateAudit(unbundled.audit, unbundled.packageLock, today),
  );

  expectFailure("expired review date at 2026-12-31 00:00 UTC", () =>
    evaluateAudit(valid.audit, valid.packageLock, "2026-12-31"),
  );
  expectFailure("stale acknowledgement", () =>
    evaluateAudit({ vulnerabilities: {} }, valid.packageLock, today),
  );

  console.log("[npm-audit] policy self-test passed");
}

function fetchAudit() {
  const failures = [];

  for (let attempt = 1; attempt <= AUDIT_ATTEMPTS; attempt += 1) {
    const result = spawnSync(
      "npm",
      ["audit", "--audit-level=high", "--omit=optional", "--json"],
      {
        encoding: "utf8",
        timeout: AUDIT_TIMEOUT_MS,
        maxBuffer: 10 * 1024 * 1024,
      },
    );

    let audit;
    let failure;
    if (result.error) {
      failure = result.error.message;
    } else {
      try {
        audit = JSON.parse(result.stdout);
      } catch {
        failure = `npm audit did not return JSON: ${result.stderr || result.stdout}`;
      }
    }

    if (audit && !audit.error) {
      return audit;
    }
    if (audit?.error) {
      failure = `npm audit failed operationally: ${JSON.stringify(audit.error)}`;
    }

    failures.push(failure);
    if (attempt < AUDIT_ATTEMPTS) {
      console.warn(
        `[npm-audit] operational attempt ${attempt}/${AUDIT_ATTEMPTS} failed; retrying in ${RETRY_DELAY_MS / 1000}s`,
      );
      Atomics.wait(retryWait, 0, 0, RETRY_DELAY_MS);
    }
  }

  throw new Error(
    `npm audit failed operationally after ${AUDIT_ATTEMPTS} attempts: ${failures.at(-1)}`,
  );
}

function runAudit() {
  const audit = fetchAudit();
  const packageLock = JSON.parse(readFileSync("package-lock.json", "utf8"));
  const outcome = evaluateAudit(audit, packageLock);
  console.log(
    `[npm-audit] acknowledged only ${outcome.acknowledged.join(", ")} (${outcome.covered} high findings, all from it); expires ${outcome.reviewBy} 00:00 UTC`,
  );
  console.log("[npm-audit] no other high or critical advisories");
}

try {
  if (process.argv.includes("--self-test")) {
    selfTest();
  } else {
    runAudit();
  }
} catch (error) {
  console.error(`[npm-audit] ERROR: ${error.message}`);
  process.exitCode = 1;
}
