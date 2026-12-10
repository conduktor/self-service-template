# Conduktor Self-Service (Terraform)

Federated Kafka resource management via GitOps, using the [Conduktor Terraform provider](https://registry.terraform.io/providers/conduktor/conduktor/latest/docs). The **platform team** defines boundaries (applications, instances, policies); **application teams** take responsibility for their own Kafka resources within those boundaries through pull requests *without the need for approval from the platform team*.

In addition to mere GitOps automation for Kafka resources, Conduktor Self-Service unlocks:
- Enforceable and reusable guardrail policies to **enforce** best practices
- Reusable templates to **encourage** best practices
- Clear data ownership
- Data product discoverability and reusability
- Granular cost attribution / chargeback
- Efficient multi-tenancy through governance

> **Application resources apply on PR approval, not on merge.** Conduktor enforces ResourcePolicies when a resource is written, and `terraform plan` never writes, so a plan can't show a policy violation. Applying on approval surfaces the violation while the PR is still open. The catch: Console can briefly hold changes that `main` does not. Read [Apply on approval](#apply-on-approval) before you adopt this template. It lists the branch protection settings this depends on.

> **Looking for the CLI version?** The `main` branch of this template manages the same resources with `conduktor apply` and YAML manifests. Pick that one unless you have a specific reason to want Terraform — see [Terraform vs. the Conduktor CLI](#terraform-vs-the-conduktor-cli) for an honest comparison.

## Key Concepts

Before diving in, understand the Conduktor self-service resource hierarchy. Each concept maps 1:1 to a Terraform resource:

| # | Concept | Terraform resource | Owner |
|---|---|---|---|
| 1 | [KafkaCluster](https://docs.conduktor.io/guide/reference/console-reference#kafkacluster) / [KafkaConnectCluster](https://docs.conduktor.io/guide/reference/console-reference#kafkaconnectcluster) -- Kafka and Kafka Connect endpoints that ApplicationInstances bind to | `conduktor_console_kafka_cluster_v2`, `conduktor_console_kafka_connect_v2` | Platform |
| 2 | [Group](https://docs.conduktor.io/guide/reference/console-reference#group) -- maps an external IdP group to Console, referenced as `spec.owner` on an Application | `conduktor_console_group_v2` | Platform |
| 3 | [Application](https://docs.conduktor.io/guide/reference/self-service-reference#application) -- a logical grouping representing a team or service | `conduktor_console_application_v1` | Platform |
| 4 | [ApplicationInstance](https://docs.conduktor.io/guide/reference/self-service-reference#applicationinstance) -- links an Application to a cluster/environment, defines ownership, creates the service account and permissions | `conduktor_console_application_instance_v1` | Platform |
| 5 | [ResourcePolicy](https://docs.conduktor.io/guide/reference/self-service-reference#resourcepolicy) -- CEL-based validation rules enforced at apply time | `conduktor_console_resource_policy_v1` | Platform |
| 6 | [ApplicationInstancePermission](https://docs.conduktor.io/guide/reference/self-service-reference#applicationinstancepermission) -- grants another application instance access to your topics | `conduktor_console_application_instance_permission_v1` | App team |
| 7 | [ApplicationGroup](https://docs.conduktor.io/guide/reference/self-service-reference#applicationgroup) -- Console UI permissions for team members within an application | `conduktor_console_application_group_v1` | App team |
| 8 | [Topic](https://docs.conduktor.io/guide/reference/kafka-reference#topic), [Subject](https://docs.conduktor.io/guide/reference/kafka-reference#subject), [Connector](https://docs.conduktor.io/guide/reference/kafka-reference#connector) -- the Kafka resources teams manage day-to-day | `conduktor_console_topic_v2`, `conduktor_console_kafka_subject_v2`, `conduktor_console_connector_v2` | App team |

Platform team resources are managed exclusively by the platform team. Application teams manage their own Kafka resources within the boundaries the platform team has defined.

> **Note on terminology:** `Group` and `ApplicationGroup` are distinct. A `Group` is a platform-managed resource granting UI permissions to a set of users; an `ApplicationGroup` is an app-managed resource granting UI permissions scoped within the application.

## Repository Structure

Terraform does not recurse into subdirectories, so **each state boundary is its own root module** -- a directory containing its own backend, provider and resources, applied independently.

```
conduktor-self-service/
├── .github/
│   ├── CODEOWNERS
│   └── workflows/
│       ├── apply-platform.yml      # AdminToken -- platform resources (excl. clusters)
│       ├── apply-clusters.yml      # AdminToken -- cluster resources, scoped per instance
│       ├── apply-app-groups.yml    # ApplicationToken -- ApplicationGroups, scoped per app
│       └── apply-apps.yml          # ApplicationInstanceToken -- scoped per app/instance
├── applications/                   # App-managed resources (each team owns their folder)
│   └── <app>/                      # ← root module (ApplicationGroups only)
│       ├── main.tf                 # backend, provider
│       ├── application-groups.tf   # Grant UI permissions (can span instances)
│       └── <instance>/             # ← root module
│           ├── main.tf             # backend, provider, cluster/instance variables
│           ├── topics.tf
│           ├── subjects.tf
│           ├── connectors.tf
│           └── instance-permissions.tf     # Grant access to another application
├── platform/                       # ← root module (platform team resources only)
│   ├── main.tf                     # backend, provider
│   ├── groups.tf                   # Console Groups (map external IdP groups → Console)
│   ├── policies.tf                 # ResourcePolicy rules
│   ├── application-<app>.tf        # Application + ApplicationInstance per app
│   ├── exceptions.tf               # Policy exception overrides (AdminToken bypasses policies)
│   └── clusters/
│       └── <instance>/             # ← root module, applied with instance-scoped credentials
│           ├── main.tf
│           ├── variables.tf
│           └── kafka-<instance>.tf
└── README.md
```

| Root module | Owner | Token Type | Purpose |
|---|---|---|---|
| `platform/` | Platform team | AdminToken | Applications, ApplicationInstances, Groups, ResourcePolicies, exceptions |
| `platform/clusters/<instance>/` | Platform team | AdminToken | KafkaCluster / KafkaConnectCluster per instance |
| `applications/<app>/` | Application team | ApplicationToken | ApplicationGroups (Console UI permissions) across the application's instances |
| `applications/<app>/<instance>/` | Application team | ApplicationInstanceToken | Day-to-day Kafka resources |

**Why `platform/` is flat.** `platform/groups.tf`, `policies.tf` and `application-<app>.tf` were separate directories in the CLI version. They are one root module here because the CLI applied them together under one state; splitting them would fragment that state for no benefit. `platform/clusters/<instance>/` stays nested because it always had its own state and credentials. Nested root modules are fine -- Terraform only reads the directory it is invoked from.

**About the `<instance>` folder slot:** an `<instance>` folder corresponds 1:1 to a Self-Service `ApplicationInstance`. Each maps to a distinct Kafka cluster binding, service account, permission set, and (often) resource policy.
The repo ships with `dev` and `prod` as example instance names, but `dev`/`stag`/`prod` is only the most familiar axis. Other dimensions that often warrant their own application instance:
- **Region / data residency** -- `prod-us-east`, `prod-eu-west`, `prod-ap-south` (latency, active-active DR, or laws that pin data to a region)
- **Data classification** -- `pii` vs `non-pii`, where PII workloads land on a cluster with tighter ACLs and encryption
- **Regulatory domain** -- `sox`, `pci`, `hipaa` -- different audit/retention rules even within prod
- **Workload tier** -- `critical`, `batch`, `analytics` -- dedicated clusters for mission-critical streaming vs. shared infrastructure for bulk/analytics
- **Tenant** (for multi-tenant apps) -- `tenant-acme`, `tenant-globex` -- isolation for noisy-neighbor, billing, or contractual reasons
- **Cluster migration** -- `legacy` vs `next-gen` -- temporary split during an upgrade or vendor swap

## How CI/CD Works

Four workflows split the work by scope, and they apply at different points:

| Workflow | Token | Pull request | Approval | Merge to main |
|---|---|---|---|---|
| `apply-apps.yml` | ApplicationInstanceToken | `terraform plan` | **`terraform apply`** | drift check |
| `apply-app-groups.yml` | ApplicationToken | `terraform plan` | **`terraform apply`** | drift check |
| `apply-platform.yml` | AdminToken | `terraform plan` | -- | `terraform apply` |
| `apply-clusters.yml` | AdminToken | `terraform plan` | -- | `terraform apply` |

- `apply-apps.yml` detects the changed `<app>/<instance>` folder and selects the matching GitHub Environment for a scoped token. Changes must be scoped to a single `<app>/<instance>` per PR.
- `apply-app-groups.yml` detects a change to the `applications/<app>/` root module and selects the `<app>` GitHub Environment, which holds the application API key. Changes must be scoped to a single application per PR. See "Application groups and API keys" below.
- `apply-platform.yml` uses the `platform` GitHub Environment and root module `platform/`.
- `apply-clusters.yml` uses per-instance GitHub Environments (e.g. `kafka-dev`, `kafka-prod`). It detects the changed `platform/clusters/<instance>/` folder and selects the matching environment so cluster credentials resolve correctly. Changes must be scoped to a single instance per PR.
- **Policy exceptions** go in `platform/exceptions.tf`. That module applies with an AdminToken, and Console skips ResourcePolicy validation for admin tokens. Application teams open the PR; only the platform team can approve (CODEOWNERS).
- **State management** is native. Resources removed from `.tf` files are destroyed on the next apply -- there is no `--enable-state` flag to set.

### Apply on approval

**`terraform plan` cannot catch ResourcePolicy violations.** Conduktor evaluates CEL rules server-side when a resource is written, and `plan` only diffs your config against state. It never asks Console whether it would accept the resource. A topic with 50 partitions produces a clean plan against a policy that caps partitions at 3. The violation only shows up at apply:

```
Error: Client Error
Unable to create topic, got error: Policies check failed:
- topic-rules-dev: Partition count has to be between 1 and 3
```

If `apply-apps.yml` applied on merge, a violation would fail on `main`, after the change had already merged. So it applies when the PR is **approved**. `apply-app-groups.yml` works the same way: application API keys also go through ResourcePolicies, so `appgroup-restrictions` violations surface at approval too. A policy violation fails the check while the PR is still open, and the team fixes it before merging. On merge, the workflow runs `terraform plan -detailed-exitcode` to confirm Console matches what was merged. It doesn't apply again.

The platform and cluster workflows keep applying on merge. They use an AdminToken, which skips ResourcePolicy (that is what makes `platform/exceptions.tf` work), so applying them earlier would catch nothing.

#### What applying before merge costs

Once an apply runs before merge, `main` is no longer the only record of what is in Console:

- **A PR approved and then closed without merging leaves its changes in Console.** To remove them, open and approve a follow-up PR for that `<app>/<instance>`. Its apply runs against `main`'s config and deletes the leftovers.
- **Commits pushed after approval merge without being applied** unless branch protection prevents it. The drift check on `main` fails when this happens.
- **A policy failure can leave a PR partly applied.** Terraform applies resources independently. If one of three topics is rejected, the other two are already in Console and in state. Fix the rejected resource and approve again. The next apply only touches what's left.
- **Any approval from someone with write access triggers the apply**, whether or not they are a CODEOWNER. The CODEOWNERS rule only affects what can merge, not what fires the workflow.

#### The merge gate is a commit status

`apply-apps.yml` and `apply-app-groups.yml` each set their own commit status on the PR's head commit, `conduktor/apply-apps` and `conduktor/apply-app-groups`. It starts as success when the PR doesn't touch that workflow's root modules, and as pending when it does. An approved apply then sets it to success or failure. Both workflows run on every PR, with no paths filter, so each status is always set.

The gate isn't the `apply` job's check, for two reasons. GitHub leaves a required check pending forever when its workflow is skipped by a paths filter. And every review, including a comment, starts the workflow, whose jobs are then skipped, and GitHub counts a skipped job as passing. A comment after a failed apply could turn the check green. A commit status is only written by the workflow's own steps, and a new push starts a new commit with no status.

#### Required branch protection on `main`

This model depends on these settings. Without them, the gaps above stay open:

- **Require a pull request before merging**, with at least one approval
- **Dismiss stale pull request approvals when new commits are pushed**, and **Require approval of the most recent reviewable push**, so every commit that merges was applied at approval
- **Require review from Code Owners**
- **Require status checks to pass**, with the commit statuses `conduktor/apply-apps` and `conduktor/apply-app-groups` as required checks, so a PR whose apply failed, or hasn't run yet, can't merge
- **Require branches to be up to date before merging**. The workflow plans against the PR merge ref (the PR combined with the current `main`), and this keeps that ref current

To limit who can trigger an apply beyond repository write access, add **required reviewers** to each `<app>-<instance>` and `<app>` GitHub Environment. Each apply then waits for a deployment approval from a named team.

### State Isolation

State isolation applies to **every** root module. The `platform`, each `kafka-<instance>`, each `<app>`, and each `<app>-<instance>` GitHub Environment carries its own `CDK_STATE_REMOTE_URI` (a distinct S3 prefix) and its own `AWS_ROLE_ARN` (an IAM role scoped to that prefix). One workflow's state cannot be read or written by another.

The workflows use GitHub OIDC federation (`aws-actions/configure-aws-credentials` with `role-to-assume`) -- no static AWS keys. Each IAM role's trust policy is pinned to its corresponding GitHub Environment.

The S3 backend uses `use_lockfile = true` for native state locking, so **no DynamoDB table is required** (Terraform >= 1.10). CI parses `CDK_STATE_REMOTE_URI` into the backend's `bucket` and `key` at `terraform init` time via `-backend-config`, which is why the `backend "s3"` blocks in this repo are intentionally near-empty.

**Cross-boundary references are literal strings, not remote state.** An ApplicationInstance names its cluster as `cluster = "kafka-dev"`, not via a `terraform_remote_state` data source. This is deliberate: a data source would require every application team's IAM role to have read access to the platform state, undermining the isolation above. The cost is that renaming a cluster requires a matching edit in the modules that reference it.

### Protect the workflows

A pull request run uses the workflow files from the PR's own branch, with the secrets of whichever GitHub Environment those files name. Branch protection and CODEOWNERS only control what merges, not what runs. Without more, anyone with write access could push a branch whose workflow prints the `platform` AdminToken. Block that with a **push ruleset**:

- **Target:** all branches. Push rulesets cover the whole repository and its forks.
- **Rule:** Restrict file paths, `.github/**/*`, which covers the workflows and CODEOWNERS.
- **Bypass list:** the platform team.

Changes to `.github/` then only come from the platform team. This relies on every credential being an environment secret, never a repository secret, and on each IAM role's OIDC trust being pinned to its environment, as described above.

On GitLab, keep the CI/CD configuration in a separate project the platform team controls (a CI/CD configuration file in another project, or a pipeline execution policy), and keep the tokens in protected environments.

### Application groups and API keys

An ApplicationGroup can grant permissions on *any* instance of its application, so a dev instance key that manages groups could grant someone access to prod. This repo therefore uses three kinds of credential, and never lets an instance key touch ApplicationGroups:

| Credential | Created by | Scope | Used by |
|---|---|---|---|
| Admin API key | Platform admin | Everything, bypasses ResourcePolicies | `apply-platform.yml`, `apply-clusters.yml` |
| Application API key | An owner of the application | Reads the application and manages its ApplicationGroups across every instance; no Kafka resources, can't create keys. Goes through ResourcePolicies | `apply-app-groups.yml` |
| Application instance API key | An owner of the application | Kafka resources of one instance | `apply-apps.yml` |

Because an application API key reaches every instance, keep it in the `<app>` GitHub Environment only, and give that environment required reviewers. Requires Console 1.49.0 or later. See [Secure application groups across environments](https://docs.conduktor.io/guide/tutorials/secure-application-groups).

#### Turn on strict application group security

Once groups are applied with application API keys, set `CDK_APPLICATIONGROUPSTRICTSECURITY=true` (`application_group_strict_security: true`) in your Console configuration. With it on, any application instance key that tries to create or change an ApplicationGroup gets a `403`, so the dev-key-reaches-prod gap is closed in Console itself, not just by repo convention. It's off by default. With the official Helm chart:

```yaml
config:
  application_group_strict_security: true
# or, as an environment variable:
# extraEnvVars:
#   - name: CDK_APPLICATIONGROUPSTRICTSECURITY
#     value: "true"
```

If you're adopting this on an existing Console, run **Settings** > **Diagnostics** > **App group security** first to see whether an instance key has already reached beyond its own environment, and move every pipeline that applies ApplicationGroups to an application API key before you turn the setting on.

## Onboarding

### Platform bootstrap (one-time)

1. Create `platform/clusters/<instance>/` for each Kafka cluster the platform will manage. Credentials come from GH Environment secrets as `TF_VAR_*` -- see `variables.tf`.
2. Add Console `Group` resources to `platform/groups.tf`, one per external IdP group. These are referenced by Applications via `spec.owner`.
3. Seed `platform/policies.tf` with the ResourcePolicies you want enforced. A default set ships with this repo (see "Included Resource Policies" below).
4. Create an S3 bucket for Terraform state, plus one IAM role per boundary scoped to its prefix, each with an OIDC trust policy pinned to its GitHub Environment.
5. Create the `platform` GitHub Environment with:
   - `CDK_API_KEY` (secret) -- AdminToken
   - `CDK_BASE_URL` (variable) -- Console URL
   - `CDK_STATE_REMOTE_URI` (variable) -- e.g., `s3://conduktor-state/platform/`
   - `AWS_ROLE_ARN` (variable) -- IAM role scoped to the platform state prefix
6. Create a `kafka-<instance>` GitHub Environment for each cluster instance (at minimum `kafka-dev`, `kafka-prod`) with:
   - `CDK_API_KEY`, `CDK_BASE_URL`, `CDK_STATE_REMOTE_URI`, `AWS_ROLE_ARN` as above, scoped to that instance
   - Cluster credential secrets: `KAFKA_BOOTSTRAP_SERVERS`, `KAFKA_CREDENTIALS`, `SR_USER`, `SR_PASSWORD`, `KAFKA_CONNECT_URL`, `KAFKA_CONNECT_USERNAME`, `KAFKA_CONNECT_PASSWORD`
7. Run Console 1.49.0 or later with strict application group security on (see "Application groups and API keys").

### Onboard a new application

#### Platform team

1. Create `platform/application-<app>.tf` with the `conduktor_console_application_v1` (its `spec.owner` referencing a Group) and one `conduktor_console_application_instance_v1` per instance. Topic/Connector/Subject policies go in the instance's `policy_ref`; ApplicationGroup policies go on the Application
2. Create an IAM role per app/instance scoped to its state prefix (e.g. `s3://conduktor-state/<app>/<instance>/`), plus one for the application's groups (e.g. `s3://conduktor-state/<app>/application-groups/`), each with OIDC trust pinned to its GitHub Environment
3. Create GitHub Environments (`<app>-<instance>`) with:
   - `CDK_API_KEY` (secret) -- ApplicationInstanceToken, from an application owner (see below)
   - `CDK_BASE_URL` (variable) -- Console URL
   - `CDK_STATE_REMOTE_URI` (variable) -- e.g., `s3://conduktor-state/<app>/<instance>/`
   - `AWS_ROLE_ARN` (variable) -- the IAM role from step 2
   Also create an `<app>` GitHub Environment for ApplicationGroups:
   - `CDK_API_KEY` (secret) -- ApplicationToken, from an application owner (see below)
   - `CDK_BASE_URL` (variable) -- Console URL
   - `CDK_STATE_REMOTE_URI` (variable) -- e.g., `s3://conduktor-state/<app>/application-groups/`
   - `AWS_ROLE_ARN` (variable) -- the groups IAM role from step 2
4. Scaffold `applications/<app>/main.tf` and `applications/<app>/<instance>/main.tf` (copy from `applications/payments/`, adjusting the `cluster` and `app_instance` defaults)
5. Add CODEOWNERS entry: `/applications/<app>/  @org/<app>-team @org/platform-team`
6. Grant the team repo write access

#### Application team

1. Mint the API keys for the GitHub Environments. Only an owner of the application (a member of the Console Group in `spec.owner`) can create them, in the **API Keys** tab of the application in Console or with the CLI, authenticated as that owner:
   ```bash
   conduktor token create application --application=<app> <app>-groups-ci               # -> <app> environment
   conduktor token create application-instance -i=<app>-<instance> <app>-<instance>-ci  # -> <app>-<instance> environment
   ```
2. Add [Topics](https://docs.conduktor.io/guide/reference/kafka-reference#topic) to `applications/<app>/<instance>/topics.tf`, matching the ApplicationInstance resource prefix (also [Subjects](https://docs.conduktor.io/guide/reference/kafka-reference#subject) and [Connectors](https://docs.conduktor.io/guide/reference/kafka-reference#connector) as needed)
3. Add `applications/<app>/application-groups.tf` to set up Console UI permissions (one root module for all instances)
4. Add `instance-permissions.tf` if cross-team topic access is needed
5. Open a PR. `terraform plan` shows the change. When a reviewer approves, the workflow applies it, and ResourcePolicy violations surface at that point. Merge once the apply check is green.

No workflow changes needed -- the detection logic handles new applications automatically.

## Working Locally

```bash
export CDK_BASE_URL="https://console.example.com"
export CDK_API_KEY="<your token>"

cd applications/payments/dev
terraform init -backend=false      # skip remote state for a local syntax check
terraform validate
terraform fmt -check -recursive
```

To plan against real state you need the backend config and AWS credentials that CI uses; in practice, let the PR do it.

## Labels Convention

| Label | Purpose | Example |
|---|---|---|
| `instance` | ApplicationInstance identifier | `dev`, `stag`, `prod` |
| `business-unit` | Organizational grouping | `finance`, `risk`, `logistics` |
| `confidentiality` | Data classification | `public`, `internal`, `restricted` |
| `team` | Owning team | `payments-owners` |

## Included Resource Policies

| Policy | Target | Description |
|---|---|---|
| `topic-naming` | Topic | Enforces `<app>.<descriptive-name>` naming |
| `topic-labels` | Topic | Requires `instance`, `business-unit`, `confidentiality`, `team` labels |
| `topic-rules-dev` | Topic | Dev instance rules (RF = 3, partitions 1-3) |
| `topic-rules-prod` | Topic | Strict rules for prod (RF = 3, partitions <= 12, retention >= 1h, ISR >= 2) |
| `subject-rules` | Subject | Requires `-key` or `-value` suffix, explicit compatibility |
| `connector-rules` | Connector | Restricts plugin classes, tasks.max <= 8 |
| `appgroup-restrictions` | ApplicationGroup | No direct members, read-only prod topic access |

CEL conditions are written as HCL heredocs. HCL heredocs do not process backslash escapes, so regex escaping (`\\.`) carries over from the YAML form verbatim.

**Where each policy attaches.** An ApplicationInstance's `policy_ref` accepts only `Topic`, `Connector` and `Subject` policies -- naming an `ApplicationGroup` policy there is rejected with `Policy with name '<name>' has ApplicationGroup but only [Connector, Topic, Subject] are allowed`. `appgroup-restrictions` is therefore referenced from the `conduktor_console_application_v1` resource, where it covers every instance of the application. `ApplicationInstancePermission` policies are cluster scoped and attach through a KafkaCluster's `policies_ref`.

## Terraform vs. the Conduktor CLI

Both approaches manage the same Console resources. Choose deliberately:

| | Terraform (this branch) | Conduktor CLI (`main`) |
|---|---|---|
| Pre-merge policy feedback | Apply on PR approval. Console can briefly hold changes that `main` doesn't | Native -- `conduktor apply --dry-run`, nothing written before merge |
| State | Terraform state in S3, one per boundary | `--enable-state` with a remote URI per boundary |
| Drift detection | `terraform plan` shows drift from real Console state | Not available |
| Deletion on removal | Native | `--enable-state` |
| Resource coverage | Every kind this repo uses has a typed resource; anything newer needs `conduktor_generic` | Whatever the API supports, immediately |
| Fits existing IaC | Plans alongside your other Terraform | Separate tool in the pipeline |

Pick Terraform if your organisation already standardises on it and values drift detection. Pick the CLI if you want the simplest pipeline and native policy dry-runs.

## Repository Layout Options

This repo co-locates platform resources and application resources in a single repository. That's one of a few reasonable layouts -- a monorepo makes policy enforcement, CODEOWNERS-based review, and cross-team changes easy to see in one place. Other teams split platform and application resources across separate repositories along organizational boundaries. The resource model and workflows work the same way either way; splitting repos just means duplicating the CI/CD wiring on the application side.

## Note on Deployment

This repo only governs objects within the Conduktor [Console](https://docs.conduktor.io/guide/reference/console-reference), [Self-Service](https://docs.conduktor.io/guide/reference/self-service-reference), and [Kafka Resource](https://docs.conduktor.io/guide/reference/kafka-reference) APIs. It does not concern itself with configuration and deployment of Conduktor Console itself.

For the sake of simplicity this repo doesn't include objects from the [Conduktor Gateway API](https://docs.conduktor.io/guide/reference/gateway-reference), but can be extended to do so -- the provider ships `conduktor_gateway_*` resources. Managing both Console and Gateway in one root module requires two `provider` blocks with `alias` and `mode = "gateway"` on the second.

As an alternative to Terraform, the [Conduktor Provisioner helm chart](https://github.com/conduktor/conduktor-public-charts/tree/main/charts/provisioner) runs the Conduktor CLI from a pod in Kubernetes -- helpful if networking restrictions prevent CI runners from reaching the API endpoint directly.

To actually configure and deploy Conduktor Console itself, we recommend the [official Conduktor Console Kubernetes helm chart](https://github.com/conduktor/conduktor-public-charts/tree/main/charts/console). See the official [Conduktor Reference Architecture Console helm values](https://github.com/conduktor/conduktor-reference-architecture/blob/main/local-stack/console-values.yaml) for a production-ready Console deployment configuration example.
