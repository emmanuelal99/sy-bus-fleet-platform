# Phase 2: CI pipeline

## **What I built**

- A GitHub Actions pipeline that automatically checks, scans, builds, signs and publishes both Docker images.
- The pipeline runs security checks before any changes can be merged into the main branch.

## **Checks on every pull request**

| Check                   | What it does                                  |
| ----------------------- | --------------------------------------------- |
| Lint and test           | Checks code quality and runs automated tests. |
| Bandit                  | Scans Python code for security issues.        |
| Gitleaks                | Checks for accidentally exposed secrets.      |
| Image (collector / API) | Scans both Docker images for vulnerabilities. |

Changes cannot be merged into `main` unless all checks pass and there are no open high or critical security alerts.

## **Supply-chain security**

- Pinned GitHub Actions to specific commit SHAs to reduce the risk of using compromised actions.
- This was particularly important following the Trivy GitHub Action attack in March 2026.
- Dependabot checks for updates to keep the actions up to date.

## **Trivy found a vulnerable image**

- Trivy detected a HIGH vulnerability in `libzstd1` (CVE-2026-124851).
- The pipeline failed and blocked the merge.
- I fixed the issue by applying Debian security updates in the Dockerfiles.

## **Signed images and SBOM**

- Used Cosign to sign Docker images without managing signing keys.
- Used GitHub's identity to handle keyless signing.
- Generated an SBOM and attached it as a signed attestation.
- Verified the image signatures from my Mac.

## **Testing secret protection**

- Tested Gitleaks by committing a fake secret using `--no-verify` to bypass local Git hooks.
- Gitleaks detected it, failed the pipeline and blocked the merge.
- Added only the specific test fingerprint to `.gitleaksignore`.
- If a real secret had been exposed, the first step would be to revoke it.

## **Evidence**

![cosign verify](evidence/phase-2/04-cosign-verify.png)
![Gitleaks blocked the fake secret](evidence/phase-2/06-gitleaks-blocked.png)
