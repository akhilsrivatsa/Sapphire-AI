import {
  buildPullRequestStack,
  canRequestPullRequestReview,
  canSubmitPullRequestReview,
  githubWriteAccess,
  latestReviews,
  normalizeGates,
  normalizeRepositoryPermission,
  normalizeReviewerCandidates,
} from "./github_pr_control.ts";

Deno.test("normalizes GitHub legacy repository permission names", () => {
  if (normalizeRepositoryPermission("write") !== "push") {
    throw new Error("GitHub write permission should enable writer actions.");
  }
  if (normalizeRepositoryPermission("read") !== "pull") {
    throw new Error("GitHub read permission should preserve reviewer access.");
  }
  if (normalizeRepositoryPermission("admin") !== "admin") {
    throw new Error("Admin permission should remain unchanged.");
  }
});

Deno.test("only repository writers can request pull request reviews", () => {
  if (!canRequestPullRequestReview("push", true, "open", false)) {
    throw new Error("Expected a repository writer to request reviews.");
  }
  if (canRequestPullRequestReview("pull", true, "open", false)) {
    throw new Error("Read access must not request reviews.");
  }
  if (canRequestPullRequestReview("admin", false, "open", false)) {
    throw new Error("Missing user write scope must deny review requests.");
  }
  if (canRequestPullRequestReview("admin", true, "closed", false)) {
    throw new Error("Closed pull requests must deny review requests.");
  }
});

Deno.test("reviewer candidates exclude the author, requester, and bots", () => {
  const reviewers = normalizeReviewerCandidates(
    [
      { login: "Author", type: "User" },
      { login: "requester", type: "User" },
      { login: "ci-bot", type: "Bot" },
      { login: "Akhil", avatar_url: "https://example.test/akhil" },
      { login: "akhil" },
      { login: "Bharath" },
    ],
    "Requester",
    "author",
  );

  if (
    reviewers.map((reviewer) => reviewer.login).join(",") !== "akhil,Bharath"
  ) {
    throw new Error(`Unexpected candidates: ${JSON.stringify(reviewers)}`);
  }
});

Deno.test("pull request authors cannot approve their own work", () => {
  const allowed = canSubmitPullRequestReview(
    "AkhilSrivatsa",
    "akhilsrivatsa",
    "admin",
    true,
    "open",
    false,
  );

  if (allowed) throw new Error("Expected self-review to be denied.");
});

Deno.test("a different authorized reviewer can submit a review", () => {
  const allowed = canSubmitPullRequestReview(
    "bharath",
    "akhilsrivatsa",
    "maintain",
    true,
    "open",
    false,
  );

  if (!allowed) throw new Error("Expected reviewer approval to be allowed.");
});

Deno.test("does not force reconnect without OAuth scope metadata", () => {
  if (githubWriteAccess(null, true) !== "unknown") {
    throw new Error("Missing scope headers must not force an OAuth loop.");
  }
  if (githubWriteAccess("", false) !== "unknown") {
    throw new Error("Empty GitHub App scope headers must remain usable.");
  }
});

Deno.test("recognizes explicit repository OAuth scopes", () => {
  if (githubWriteAccess("read:org, repo", true) !== "granted") {
    throw new Error("repo should grant private repository writes.");
  }
  if (githubWriteAccess("public_repo, read:org", false) !== "granted") {
    throw new Error("public_repo should grant public repository writes.");
  }
  if (githubWriteAccess("public_repo, read:org", true) !== "missing") {
    throw new Error("public_repo must not grant private repository writes.");
  }
  if (githubWriteAccess("read:org", false) !== "missing") {
    throw new Error("An explicit non-write scope set should require consent.");
  }
});

Deno.test("normalizes checks and statuses without duplicate contexts", () => {
  const gates = normalizeGates(
    [
      {
        name: "build",
        status: "completed",
        conclusion: "success",
        details_url: "https://example.test/build",
      },
      { name: "lint", status: "in_progress", conclusion: null },
    ],
    [
      { context: "build", state: "failure" },
      { context: "security", state: "failure" },
    ],
    new Set(["Build", "security", "required-but-missing"]),
  );

  if (gates.length !== 4) throw new Error(JSON.stringify(gates));
  if (gates[0].name !== "security" || gates[0].state !== "failure") {
    throw new Error(
      `Expected required failure first: ${JSON.stringify(gates)}`,
    );
  }
  const build = gates.find((gate) => gate.name === "build");
  if (build?.state !== "success" || build.source !== "check") {
    throw new Error(`Expected check run to win: ${JSON.stringify(build)}`);
  }
  const missing = gates.find((gate) => gate.name === "required-but-missing");
  if (missing?.state !== "pending" || missing.required !== true) {
    throw new Error(
      `Expected a missing required gate: ${JSON.stringify(gates)}`,
    );
  }
});

Deno.test("keeps only the latest submitted review per GitHub user", () => {
  const reviews = latestReviews([
    {
      id: 1,
      state: "CHANGES_REQUESTED",
      submitted_at: "2026-08-30T10:00:00Z",
      user: { login: "akhil" },
    },
    {
      id: 2,
      state: "APPROVED",
      submitted_at: "2026-08-30T11:00:00Z",
      user: { login: "akhil" },
    },
    {
      id: 3,
      state: "COMMENTED",
      submitted_at: "2026-08-30T11:30:00Z",
      user: { login: "akhil" },
    },
    {
      id: 4,
      state: "COMMENTED",
      submitted_at: "2026-08-30T11:45:00Z",
      user: { login: "bharath" },
    },
  ]);

  if (reviews.length !== 2) throw new Error(JSON.stringify(reviews));
  if (
    reviews.find((review) => review.login === "akhil")?.state !== "approved"
  ) {
    throw new Error(`Expected latest review: ${JSON.stringify(reviews)}`);
  }
});

Deno.test("derives downstack and upstack pull requests from branch bases", () => {
  const repo = { full_name: "acme/product" };
  const stack = buildPullRequestStack(
    [
      {
        number: 10,
        title: "schema",
        draft: false,
        html_url: "https://example.test/10",
        head: { ref: "schema", repo },
        base: { ref: "main", repo },
      },
      {
        number: 11,
        title: "api",
        draft: false,
        html_url: "https://example.test/11",
        head: { ref: "api", repo },
        base: { ref: "schema", repo },
      },
      {
        number: 12,
        title: "ui",
        draft: true,
        html_url: "https://example.test/12",
        head: { ref: "ui", repo },
        base: { ref: "api", repo },
      },
    ],
    11,
    repo.full_name,
  );

  const summary = stack.map((pull) => `${pull.number}:${pull.relation}`).join(
    ",",
  );
  if (summary !== "10:downstack,11:current,12:upstack") {
    throw new Error(`Unexpected stack: ${summary}`);
  }
});
