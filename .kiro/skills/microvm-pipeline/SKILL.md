---
name: microvm-pipeline
description: Split pipeline that divides one request into a "lead (shared foundation) task" and "parallelizable tasks", has kiro-cli on a MicroVM implement each task, merges the lead task into an integration branch before running the parallel tasks on top of it, merges all parallel tasks, runs a multi-model review on the whole, handles review findings on MicroVM as well, and finally opens one PR from the single integration branch. Task decomposition, lead, parallel, merge, review, the fix loop and the PR are all executed in one run_workflow. Use it when the user explicitly asks to start it, for example "use the microVM split pipeline", "split the request and let MicroVMs work on it in parallel" or "implement this with the MicroVM pipeline".
---

# microvm-pipeline

A dynamic pipeline that implements one implementation request using several kiro-cli instances on MicroVMs. It runs **task decomposition -> lead task -> lead merge -> parallel tasks -> merge of all parallel tasks -> one multi-model review of the whole -> fix loop for findings -> (optional) verify -> PR** inside **a single run_workflow**. The verify step runs the app on a separate verification MicroVM and collects screenshots; it runs only when the user opts in (see "Verification step").

The step-specific rules have their primary source in the dedicated agent definitions under `.kiro/agents/` (microvm-split / microvm-run / microvm-merge / microvm-pr). This skill keeps only the overall structure, the review policy and the pause mediation, and does not duplicate the same rules.

The role of this skill is to receive a request, assemble one workflow (the workflowPrompt of run_workflow) and start it, and to mediate when the workflow pauses and asks for a user decision. The number of splits and the dependencies change with each request, so this is not a fixed recipe; the workflowPrompt is generated every time. A decomposition step is placed at the head of the workflow, and its result is used to generate the following steps dynamically through `replace_remaining`.

## Responsibility boundary (most important)

- **kiro-cli inside the MicroVM**: only "the implementation itself" of each task (clone -> create branch -> work -> commit -> push). It does not merge, create PRs or review.
- **Local-side steps in the workflow (outside the MicroVM)**: creating the integration branch, starting `kiro-microvm run` and collecting its results, merging, deleting merged work branches, and creating the PR. Git operations and merges are not delegated to the MicroVM; the dedicated agents (microvm-run / microvm-merge / microvm-pr) do them.
- **Review/aggregation steps in the workflow**: the multi-model review and the aggregation.
- **This skill (the orchestrator)**: asks for the inputs, assembles and starts the workflow, and mediates user decisions when it pauses.

## Prerequisites

- It uses the same MicroVM execution base as the run-microvm skill (`.kiro/skills/run-microvm/SKILL.md`). The microvm-run agent (`.kiro/agents/microvm-run.md`) runs each task following the run-microvm skill.
- The `kiro-microvm` command must be on PATH. It does not depend on the current directory, so the workflow does not need to run inside the devtool repository. If it is missing, ask the user to install it (`pipx install ./packages/runs-cli`, or run `scripts/install.sh`, which prints the instructions) and stop.
- GitHub flow only. REPO_URL is required (https://github.com/owner/repo.git). Deployment must be done, the secrets (kiro-api-key / github-token) populated, AWS SSO valid and gh authenticated. If anything is missing, stop and report following the guards of the run-microvm skill.
- **The AWS profile is a required input. There is no default fallback** (public-release premise). Ask the user every time in step 1, state it in the workflowPrompt, and pass it to each step.
- The GitHub flow of the MicroVM goes only as far as "clone the given base branch -> create a kiro/<requestId> branch and work -> push"; it does not merge. The base is passed to run-microvm as the base branch (`--base-branch`).
- The author of the implementation commits made on the MicroVM is set at deploy time (`kiro-bot <kiro-bot@users.noreply.github.com>` when unspecified; see the README section on configuring the commit author). The pipeline and individual runs do not change it. The merge commits made by microvm-merge use the author of the local git configuration. If you want both to use the same identity, set the same author as the local one (an email tied to the GitHub account) at deploy time.
- Only for the verify step (opt-in): the verification stack must be deployed (`VerifyExecutionRoleArn` output and the `kiro-microvm-verify` image) and the read-only PAT secret `kiro-microvm/github-token-readonly` populated. See `docs/verify-artifacts.md`. If either is missing, report it and ask the user whether to skip the verify step.
- The review follows workflow-review.md (the user's global steering): two parallel lines, a mid-tier Claude and a mid-tier GPT, plus a mid-tier aggregation. Do not use top-tier models or high effort. Resolve model IDs from the live list of the execution environment (do not hard-code them).

## Branch structure

```
main
 └─ integration branch (feature/<feature-name>)                 <- created from main by microvm-merge and pushed to origin
     ├─ lead task      : clone with the integration branch as base -> kiro/<reqId> -> push -> merge into the integration branch -> update origin -> delete kiro/<reqId>
     ├─ parallel task A: clone with the updated integration branch as base -> kiro/<reqId> -> push ┐
     ├─ parallel task B: same as above                                                              ├ merge one by one after all finish -> delete each kiro/<reqId>
     └─ parallel task C: same as above                                                              ┘
     (after all parallel merges) multi-model review of the whole integration branch
     ├─ fix-up         : if there are findings, MicroVM fixes them on a new kiro/<reqId2> -> push -> merge -> delete kiro/<reqId2> -> re-review (max 3)
     ├─ verify (opt-in): verification MicroVM (--verify) clones the integration branch read-only, runs the app, returns screenshots and per-expectation records (nothing is pushed or merged)
 -> once APPROVED, create the PR integration branch -> main
```

A work branch kiro/<requestId> is deleted from origin after it has been merged into the integration branch and pushed. See `.kiro/agents/microvm-merge.md` for the confirmation steps and the exceptions.

**Naming the integration branch**: a name that tells what the request (feature) is. Example: `feature/user-auth`. Do not include tool or pipeline names such as `microvm-pipeline`. The feature name is decided from the request in the decomposition step.

## Review and finding-handling policy (confirmed decisions)

- **Review timing**: do not review the parallel tasks individually. **After all parallel tasks have been merged into the integration branch, review the whole integration branch (the diff against main) exactly once** with the multi-model review. The lead task is part of the integration branch, so it is reviewed together. Consistency across tasks is checked here.
- **Fixes always go on a new branch, on MicroVM**: findings for which the aggregated verdict is not APPROVED and the user decides "fix" are fixed on a MicroVM. A fix **must always create a new kiro/<requestId>** (never reuse an existing branch). Use the latest integration branch to be fixed as the base branch, have it cloned, and give the gist of the findings (target files and what to change) in the PROMPT. After the push, microvm-merge merges it into the integration branch and the review runs again.
- **Loop limit**: the review -> fix implementation loop has maxIterations 3. If it does not reach APPROVED in 3 rounds, pause with onMaxIterations.
- **Triage after aggregation (the orchestrator decides)**: in a round where the aggregated verdict is not APPROVED, pause with send_message(severity=warning) so the orchestrator can triage. The orchestrator sorts each finding into "fix / reject / defer" without asking the user, and continues the loop. Triage checks: the finding targets this branch's own change (not a diff inherited from the base branch), it does not contradict the design docs / ADR / confirmed specifications, and blocking vs non-blocking. Rejected and deferred findings stay in the review finding with status=rejected and a rejectionReason. Report the result to the user in 1-2 lines. Return to the user only when: (a) the triage touches the user's stated requirements or a confirmed specification, (b) maxIterations is reached, (c) the same point is raised again across a rejection for 2 or more rounds. If APPROVED, do not pause and go to the PR.
- **Reject findings that contradict confirmed specifications**: the aggregation step verifies whether each finding concerns the changes of this branch (the diff from base), and keeps the findings that contradict the confirmed policy or design with a rejection reason (do not bury them; keep them).

## Verification step (optional, opt-in)

Runs the app of the integration branch on a verification MicroVM and collects evidence (screenshots and per-expectation records). The mechanism is described in `docs/verify-artifacts.md`; the agent rules are in `.kiro/agents/microvm-run.md` ("Verification runs") and `.kiro/agents/microvm-pr.md` ("Attaching verification artifacts").

- **Opt-in only**: run it only when the user asks for it in step 1. Suggest it when the request changes a UI or a web app; never start it on your own. Tasks without an app are not affected.
- **Position**: after the fix loop ends (APPROVED, or the loop finished with the user's decision) and before the recurrence-prevention check. The check then also sees failures of the verify step.
- **Inputs**: the PROMPT states how to start the app, the steps and the expectations, with an identifier per expectation (for example E1, E2). Scenarios stored in S3 under `scenarios/<scenarioId>/` are read only by the verification role; the PROMPT tells the run to fetch them. Creating and storing scenarios is out of scope here (see Issue #28).
- **Run**: microvm-run starts `kiro-microvm run --verify` with the integration branch as base. The run only clones and operates the app; it does not push, so the push cross-checks do not apply. Run it with the same AWS_PROFILE.
- **Collect**: report the per-expectation records (`report.md` / `report.json`), the screenshot list, and `skippedArtifacts` (the size and count limit are in `docs/verify-image-measurement.md`). Report facts only.
- **No judgement here**: pass/fail, pass rate and how much of the result goes back to the implementation side are decided by the orchestrator, not by this step or the verification MicroVM. Show the facts to the user and let the user decide.
- **PR**: microvm-pr attaches the screenshots to the PR body (images are unmasked; the test data of the app must not contain secrets).
- **Failure**: `ok=false`, an unresolved verify image or role, or a run that did not start (expired credentials) pauses the workflow with send_message(warning). Do not retry or skip on your own.

## Lint policy (required when the repository has a linter)

- **Applies when a lint is defined**: a `lint` script in package.json, or a linter config in the repository (ESLint, Ruff, etc.). If none exists, skip and say so in the step report.
- **When to run**: in every MicroVM implementation task (lead / parallel / fix), run lint before the final commit and push. Run it once more on the integration branch after merge-all and before the pr step.
- **Fixable findings**: fix them (auto-fix or a direct edit) and re-run lint until it passes. Format and style violations are in this group.
- **Findings that need a decision**: do not decide on your own. Examples: a rule that conflicts with the confirmed design, a fix that changes behavior, a rule that would need to be disabled or relaxed. Stop and ask the user (send_message severity=warning with the rule, file, line and the options).
- **Never bypass**: do not add lint-disable comments, loosen the lint config, or skip the step to make it pass without the user's approval.
- **Report**: each step reports the lint command, the result (pass / fixed / pending decision), and the files changed by fixes.

## Recurrence-prevention check step (mandatory, never skipped)
Runs for every target repository, after the fix loop ends (APPROVED, or the loop finished with the user's decision) and after the verify step if there is one, and before the pr step. Do not skip it even when there were no findings; then report "no findings" and still do the steering inventory part.
- **Inputs**: all review findings of the run (including rejected / deferred ones), failed or retried MicroVM runs (ok=false, failed push, lint failures), and the target repository's steering / rule documents (e.g. `.kiro/steering/`, `packages/image/steering/`).
- **Primary judgement (the agent decides, not the user)**: for each finding or failure, decide "checkable / not checkable" by a deterministic check (lint rule, test, script, hook), with a one-line reason, and decide "add / do not add" with a reason. Prefer a check when the criterion is mechanical and false positives are rare. Not checkable examples: design taste, naming judgement, scope judgement.
- **Steering inventory**: list each constraint of the steering documents and classify it as enforceable / conditionally enforceable / not enforceable with the means or the reason. Pick at most one new candidate per run and record why.
- **No linter in the target repository**: do not install one on your own. Present it as an "adoption proposal" (tool, target, the command, expected effect) and wait for the user.
- **Present before the pr step**: pause with send_message(severity=warning) and show the table (finding / checkable or not / reason / add or not), the inventory result and any adoption proposals. Adjust to the user's answer. Never create the PR before the answer.
- **Executing additions**: per the user's answer, either (a) throw the check as a separate task to MicroVM (new `kiro/<requestId>`, merged into the integration branch before the pr step, with tests that run and pass) or (b) leave it as an Issue (the body states the finding, the proposed check and the done criteria). Default proposal: (a) for a small check with a clear criterion, (b) when a design decision is involved. Replace the corresponding steering wording when a check takes over a constraint.
- **Secret scan (this repository)**: on the integration branch after merge-all and before the pr step, the general agent runs `python3 scripts/check_secrets.py <base>` with the base decided in step 1 (default origin/main). Any non-zero exit stops before the pr step: 1 = detected, 2 = execution error; report either with send_message warning and pause. It scans only added lines of the diff; logs and commit messages are out of scope. The script is not in the MicroVM image, so it is not run inside MicroVM tasks.
- **Record**: put the gist of the result in the PR body. Do not write a record file into the target repository (no `docs/recurrence-check-*.md`).
## Procedure

### 1. Ask the user for the inputs

- **AWS_PROFILE** (required): the AWS profile name to use. Never assume a default; always ask (no fallback, for public release). State it in the workflowPrompt and pass it to each MicroVM execution step as `AWS_PROFILE=<profile>`.
- **REPO_URL** (required): the target repository (https://github.com/owner/repo.git).
- **Request** (required): the overall picture of the work to implement.
- The base defaults to main (the branch the integration branch is created from). Ask if another origin is needed.
- **Verification** (optional): ask only when the request touches a UI or a web app. If the user wants it, also get how to start the app and the expectations (or the S3 scenario ID). Default is no verification.

### 2. Assemble and start one workflow

Describe one pipeline in the workflowPrompt of run_workflow and start it. The result of the leading split step is used to generate the following steps dynamically through `replace_remaining` (microvm-split does the generation). Each step uses the dedicated agent below. The rule text lives in each agent definition; do not copy it into the workflowPrompt.

| Step | Responsible agent |
| --- | --- |
| split | microvm-split |
| setup | microvm-merge |
| lead (if there is a lead task) | microvm-run -> microvm-merge |
| parallel (join allSettled, max 3) | microvm-run |
| merge-all | microvm-merge |
| review | semantic_reviewer x 2 (mid-tier Claude / mid-tier GPT) + wf-review-aggregator |
| fix-loop (maxIterations 3) | microvm-run -> microvm-merge -> re-review |
| verify (optional, opt-in) | microvm-run (`--verify`); the images go to the PR through microvm-pr |
| check-proposal (mandatory) | general agent runs the judgement and presents to the user (no wf-coder); if (a), hand the check to a new MicroVM task: microvm-run -> microvm-merge |
| pr | microvm-pr |

Always include in the workflowPrompt:
- Run-specific values: AWS_PROFILE, REPO_URL, the request, and the base (default main).
- Each step uses the dedicated agent in the table above.
- The gist of the review policy: once after all parallel merges, mid-tier Claude + mid-tier GPT + mid-tier aggregation (model IDs resolved from the live list, never hard-coded). Fixes always go on a new branch on MicroVM, maxIterations 3, pause in a round that is not APPROVED and let the orchestrator triage (ask the user only in the cases listed in the mediation section). Keep findings that contradict confirmed specifications with a rejection reason.
- The gist of the verification step, only when the user opted in: after the fix loop and before the recurrence-prevention check, run `--verify` with the PROMPT's app start command and expectations, collect facts and screenshots, make no pass/fail judgement, and pause on failure. Omit it entirely when the user did not opt in.
- The gist of the lint policy: if the repository has a linter, run it in every implementation task before push and on the integration branch before the pr step. Fix what can be fixed; pause with send_message(warning) for anything that needs a decision. Never bypass lint.
- The gist of the recurrence-prevention check step: mandatory between the fix loop and the pr step, never skipped. Judge each finding as checkable / not checkable, inventory steering constraints, propose a linter instead of installing one, and pause to present the result before the pr step.
- Language of the pipeline artifacts: the prose of artifacts is written in Japanese. Commits are a single-line Conventional Commits message (in Japanese). PR bodies are written in Japanese.

### 3. Mediation when paused (you)

When the workflow pauses with send_message(warning), mediate to the user according to the content:

- **Split approval (the decomposition warning from the split step)**: the user does not review it. You (the orchestrator) read `split.md` yourself and check that the files do not overlap between parallel tasks, the shared files are in the lead, the dependencies are consistent, and each PROMPT is self-contained. If there is no problem, approve by replying to the split step with send_message and let it proceed; tell the user only the outcome in one line. If there is a problem, send the fix request to the split step. Ask the user only when the decomposition conflicts with the user's stated requirements.
- **A MicroVM run of the lead / parallel / fix step has ok=false, a failed push, or did not run (expired credentials, etc.)**: present the facts and ask the user to choose retry, abort or manual handling. Do not push ahead on your own.
- **The review aggregation is not APPROVED**: you triage. Read the aggregated result and sort each finding into "fix / reject / defer" yourself, then tell the user the outcome in 1-2 lines (do not wait for a reply). Ask the user instead only when the triage touches the user's stated requirements or a confirmed specification, or the same point recurs across a rejection for 2 or more rounds.
  - "Fix": continue the fix-loop with update_workflow (extend_repeat or resume). In the next round's fixing MicroVM run, state explicitly which findings to fix and which to reject or defer. Tell the workflow that rejected or deferred findings should be left in the matching review finding with status=rejected / rejectionReason.
  - "No action needed (all misjudgement / non-blocking)": complete the loop with update_status and proceed to the pr step.
- **The first review aggregation (review-r1-aggregate) is APPROVED**: no pause is raised, but the fix-loop still starts and its steps only return SKIPPED. As soon as you are notified that review-r1-aggregate completed with APPROVED, close the loop with update_workflow update_status (nodeId `fix-loop`, status `completed`) so the SKIPPED sessions are not spawned. Check the verdict in review.json first.
- **The verify step fails or cannot start** (`ok=false`, verify image or role unresolved, expired credentials, a clone authentication error of the read-only PAT): present the facts and ask the user to choose retry, skip the verify step, or abort. Do not skip it on your own.
- **The verify step finishes**: show the user the per-expectation records and the screenshots (open the images locally if useful) and let the user judge. Do not state pass/fail on your own.
- **A lint finding needs a decision**: present the rule, file, line and the options (fix by behavior change, relax the rule, defer) and ask the user to choose. Do not disable or relax lint on your own.
- **Recurrence-prevention check proposal**: present the table and adoption proposals, ask the user to adjust (add / do not add, MicroVM task or Issue), then continue to the pr step.
- **maxIterations reached**: summarize the remaining findings and ask the user whether to run one more round (extend_repeat) or to finish with the findings left (update_status completed). Do not rewrite the verdict to APPROVED on your own.

## Notes

- Do not push ahead automatically on a failure (ok=false, failed push, not run, non-trivial conflict) Always pause and ask the user to decide. An unapproved review is the exception: the orchestrator triages it (see the mediation section).
- Keep the whole process in a single run_workflow. Do not start a separate run_workflow for each phase.
- The merge target is always the integration branch. Never merge directly into main (the final step goes through a PR).
- Follow the microvm-merge definition for conflicts during sequential merges. Ask the user to decide non-trivial conflicts.
- Keep this skill aligned with the behavior of the `kiro-microvm` CLI and the run-microvm skill. If they change, follow with the dedicated agent definitions and this skill.
