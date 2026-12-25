# Agent guide

## Maintenance mode
- Avoid major version updates of anything, unless a security fix needs them.
- Keep up with security updates.
- Prefer the smallest change that solves the task.

## Public repo
- Never commit or post secrets, tokens, user data, prod data or counts, internal hostnames that are not already public, or step-by-step attack-useful details.
- Account IDs and ARNs are not secrets, but do not add new sensitive detail.
- PR bodies, comments, and CI logs are public too.

## How to work here
```bash
poetry install                                  # setup (Python 3.14, Poetry 2+)
poetry run pytest                               # test
poetry run ruff check . && poetry run ruff format --check .   # lint, as CI does
make ci                                         # lint + tests with coverage + bandit
```
- PRs build only. Images push only from `master`.
- A merge to `master` deploys to production after a maintainer approves the run.
- One PR per change.
- The org PR reviewer blocks dependencies that are less than 72 hours old.
- Deploy, rollback, secrets, and logs: [OPS.md](OPS.md). CI and AWS security setup: [.github/SETUP.md](.github/SETUP.md).
- Never approve a production deployment, deploy by hand, run prod commands, or change AWS or GitHub settings without an explicit human OK.
- pybot and back-end share the same CI, AWS, deploy, and dependency setup. Keep changes in sync: when you improve something in one (CI, docs, runbook, deps policy, tooling), make the same change in `OperationCode/back-end`, or note why it does not apply.
- Infrastructure (ECS services, task definitions, IAM roles, ECR, load balancers) lives in `OperationCode/operationcode_infra` (Terraform). Change it there through a PR. Never hand-edit AWS. Many changes here need a matching infra change.
