# SY Bus Fleet Platform

> **Status: work in progress.** Phases 0 to 4 are complete: both services run on
> AWS ECS Fargate and every merge to `main` is deployed automatically. The next
> phases (CloudFront + WAF, monitoring and load testing) are not built yet.

A live map of buses in Sheffield and Rotherham, built on AWS ECS Fargate as a DevOps
portfolio project. A **collector** service pulls live bus positions from the Bus Open
Data Service (BODS, SIRI-VM format) and a **Fleet API** (FastAPI) serves them to a
Leaflet map.

**Stack:** Python 3.12, FastAPI, DynamoDB, ECS Fargate (arm64), ALB, CloudFront + WAF,
Terraform, GitHub Actions (OIDC), Ruff, Bandit, Gitleaks, Trivy, Cosign, Checkov.

## CI/CD pipelines

| Workflow | Runs on | What it does |
|---|---|---|
| [`ci.yml`](.github/workflows/ci.yml) | Every pull request and every push to `main` | Lint, test and security-scan the code; build and scan the images; on `main`, publish, sign and attach an SBOM |
| [`deploy.yml`](.github/workflows/deploy.yml) | After CI succeeds on `main` (or run manually) | Verify the image signature, copy it to ECR and roll it out to ECS Fargate |
| [`terraform.yml`](.github/workflows/terraform.yml) | Changes under `infra/terraform/app` (or to the workflow itself) | Plan on pull requests; apply on `main` only after a manual approval |

In `ci.yml` and `deploy.yml` every action is pinned to a full commit SHA rather
than a movable tag (`terraform.yml` still uses the `actions/checkout@v4` tag).
Every job starts with read-only permissions and asks only for what it needs.

## The security tools

| Tool | What it does | Where it runs |
|---|---|---|
| **Ruff** | Python linter and formatter: catches bugs, unused code and style problems | Pre-commit hook and CI (`quality` job) |
| **Bandit** | Static security analysis (SAST) for Python. Reads the source and flags risky patterns such as hardcoded passwords, `eval`, shell injection, weak crypto and insecure requests | CI (`bandit` job) |
| **Gitleaks** | Searches commits for secrets (API keys, tokens, passwords, private keys) using pattern and entropy rules | Pre-commit hook and CI (`gitleaks` job) |
| **Trivy** | Scans the built container image for known vulnerabilities (CVEs) in OS packages and Python libraries | CI (`images` job) |
| **Cosign** | Signs container images (Sigstore). Signing is "keyless": GitHub's OIDC identity is the proof, so there is no private key to store or leak. The deploy pipeline checks the signature before releasing anything | CI signs, Deploy verifies |
| **Checkov** | Scans the Terraform code in `infra/terraform` for insecure settings, such as public S3 buckets, missing encryption, open security groups or too-wide IAM. It runs on every pull request, and the ruleset on `main` makes it a required check, so a Terraform change cannot be merged, and therefore cannot be applied, until Checkov passes | CI (`checkov` job) |

Bandit, Trivy and Checkov also upload their results to the repo's **Security** tab
(SARIF format), so findings can be reviewed there and not only in the logs.

### How Python code quality is checked

1. **On your machine:** the pre-commit hook runs `ruff check` and `ruff format`
   before each commit.
2. **In CI** (`quality` job): `ruff check .` (lint), `ruff format --check .`
   (formatting) and `pytest -v` (tests). If any of them fails, the pull request
   fails and no image is built.

### How Gitleaks scans for secrets

Gitleaks runs at two points:

1. **Pre-commit hook:** scans the staged changes, so a secret is stopped before
   it is even committed.
2. **CI** (`gitleaks` job): checks out the full Git history and scans only the
   new commits. On a pull request that is `base..head` (the commits in the PR);
   on a push to `main` it is `before..after` (the commits just merged). Findings
   are redacted in the log (`--redact`), so the scan never prints the secret it
   found. Any finding fails the job.

### How secrets are kept out of the code

The BODS API key is the only application secret. It is never stored in the
repo:

- **Locally** it lives in `.env`, which Git ignores.
- **In AWS** it lives in **Secrets Manager**, and the ECS task reads it at runtime.
- **The pipelines store no AWS keys.** GitHub Actions logs in to AWS through
  **OIDC**: each job gets short-lived credentials for one IAM role, and each role
  trusts only one kind of job in this repo:
  - **plan role:** pull requests only (read-only)
  - **apply role:** jobs in the `infra` environment only
  - **deploy role:** jobs in the `production` environment only

  Role ARNs and the state bucket name are GitHub *variables*, because they are
  identifiers, not secrets.
- The only token used is GitHub's built-in `GITHUB_TOKEN`, which expires when
  the job ends.

### How hardcoded secrets are caught

Several independent checks look for hardcoded secrets:

| Layer | Catches | Blocks? |
|---|---|---|
| Gitleaks (pre-commit) | Secrets in staged changes, before the commit exists | Yes, the commit |
| Gitleaks (CI) | Secrets in any commit of a pull request or push, even if a later commit deleted them | Yes, the job fails |
| Bandit | Hardcoded passwords in Python (e.g. `password = "..."` or a password passed as a default argument) | No. Bandit rates these as low severity, and the gate only fails on medium or high, so they appear in the Security tab only |
| Checkov | Credentials written into Terraform (e.g. AWS access keys in a provider block) | Yes, the job fails, and the pull request cannot be merged |

Gitleaks looks for known key formats and random-looking strings, so it reliably
catches real API keys and tokens. A short, simple password may get past it, which
is why the Bandit findings are worth reviewing.

## What happens when code is pushed to `main`

Code reaches `main` only by merging a pull request: the `protect-main` ruleset
blocks direct pushes, with no bypass. Before a merge, the ruleset requires:

- the **Checkov** check to pass, and
- no new high or critical code-scanning alerts from Bandit, Trivy, Checkov or
  CodeQL.

The other CI jobs (lint and test, Gitleaks, the image builds) also run on the pull
request, but they are not required checks. After the merge, this runs:

<p align="center">
  <a href="docs/images/push-to-main.png">
    <img src="docs/images/push-to-main.png" width="550"
         alt="What happens on a push to main: CI checks, image build and signing, then deploy to ECS; Terraform runs separately after approval">
  </a>
</p>

**1. CI** ([`ci.yml`](.github/workflows/ci.yml))

1. `quality`, `bandit`, `gitleaks` and `checkov` run in parallel.
2. Only when the first three pass, the `images` job builds the **collector** and
   **api** images for arm64, on a native ARM runner that matches Fargate Graviton.
3. Trivy scans each image. A fixable critical or high vulnerability fails the build.
4. The image is pushed to GitHub Container Registry (GHCR), tagged with the commit
   SHA and `main`.
5. Cosign signs the image by its **digest** (a hash of its exact contents).
6. An SBOM (a list of every package inside the image) is generated with Syft and
   attached to the image as a signed attestation.

**2. Deploy** ([`deploy.yml`](.github/workflows/deploy.yml)) starts only if the
whole CI run succeeded, Checkov included. For each service it:

1. Checks the commit SHA is a full 40-character SHA.
2. Looks up the image digest in GHCR.
3. **Verifies the Cosign signature.** It accepts only images signed by this
   repo's `ci.yml` running on `main`. An image built anywhere else is rejected.
   (A manual run started from another branch would use that branch's copy of
   `deploy.yml`, so the `production` environment still needs a rule limiting it
   to `main`.)
4. Logs in to AWS with the deploy role (OIDC, `production` environment).
5. Copies the image to Amazon ECR and checks the digest did not change, which
   proves ECR holds exactly the image that was signed.
6. Registers a new ECS task definition revision that points at that digest and
   sets `APP_VERSION` to the commit SHA.
7. Updates the ECS service and checks every 15 seconds, for up to 20 minutes.
   If the new tasks keep failing to start or fail health checks (circuit breaker),
   or the API starts returning server errors (CloudWatch alarm), ECS rolls back
   and the job fails.

**3. Terraform** ([`terraform.yml`](.github/workflows/terraform.yml)) runs only
if the merge changed `infra/terraform/app` or the workflow itself. It runs
alongside CI and does not wait for it. The `apply` job **pauses until it is
approved** in the `infra` GitHub environment. After approval it runs
`terraform plan` and applies exactly that saved plan. On pull requests the same
workflow runs `fmt`, `validate` and `plan` with a read-only role, and posts the
plan to the job summary for review.

## Project progress

- [x] Phase 0: repo, folder structure, pre-commit (Ruff + Gitleaks), BODS key tested
- [x] Phase 1: collector and Fleet API running locally with Docker Compose
- [x] Phase 2: CI pipeline: tests, Bandit, Gitleaks, Trivy, signed images and SBOMs ([write-up](docs/phase-2.md))
- [x] Phase 3: Terraform foundation (VPC, flow logs, ECR, remote state), Checkov
      and the reviewed Terraform pipeline
- [x] Phase 4: ECS Fargate services, ALB, autoscaling, automatic rollback and the
      deploy pipeline ([write-up](docs/phase-4.md))
- [ ] Next: CloudFront + WAF, monitoring and k6 load testing

Screenshots for each phase are in [`docs/evidence/`](docs/evidence/).
