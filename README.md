# 🔐 Azure Container Supply Chain Pipeline

![Azure](https://img.shields.io/badge/Azure-0078D4?style=flat&logo=microsoftazure&logoColor=white)
![Terraform](https://img.shields.io/badge/Terraform-7B42BC?style=flat&logo=terraform&logoColor=white)
![GitHub Actions](https://img.shields.io/badge/GitHub_Actions-2088FF?style=flat&logo=githubactions&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-2496ED?style=flat&logo=docker&logoColor=white)
![Trivy](https://img.shields.io/badge/Trivy-1904DA?style=flat&logo=aqua&logoColor=white)
![Level](https://img.shields.io/badge/Level-Intermediate-orange?style=flat)

> **Build it, scan it, prove what's inside it, then promote it.** A GitHub Actions pipeline that pushes a container image to a staging Azure Container Registry, gates it on a Trivy vulnerability scan, generates SBOMs, and promotes the exact same image to production, signing in to Azure with OIDC and short-lived tokens.

**Author:** Romy Francis ([@R-Cipher](https://github.com/R-Cipher))

🎥 **Walkthrough video:** [Trivy and Terraform Secure Image Promotion](https://www.loom.com/share/5d8d4f1e98bb44a2abe4bcdb98dc7a69)

---

## 📋 At a Glance

| | |
|---|---|
| **Cloud** | Microsoft Azure |
| **Region** | East US |
| **IaC** | Terraform, AzureRM `~> 3.0` (locked `3.117.1`), AzureAD `~> 2.0` (locked `2.53.1`) |
| **CI/CD** | GitHub Actions (`container-pipeline.yml`) |
| **Resources managed** | 14 (3 Azure, 5 role assignments, 6 Entra ID) |
| **Registries** | 2 × Azure Container Registry, Basic tier |
| **Security gates** | Trivy (HIGH/CRITICAL), CycloneDX + SPDX SBOMs, non-root image, OIDC login |
| **Sample app** | Flask service on port `8080` (`/` and `/version`) |

---

## 📑 Table of Contents

1. [Objective](#1--objective)
2. [Architecture](#2--architecture)
3. [Key Concepts](#3--key-concepts)
4. [Design Decisions](#4--design-decisions)
5. [Prerequisites](#5--prerequisites)
6. [Project Structure and Naming](#6--project-structure-and-naming)
7. [The Code](#7--the-code)
8. [Deployment](#8--deployment)
9. [How the Pipeline Runs](#9--how-the-pipeline-runs)
10. [Validation](#10--validation)
11. [Troubleshooting](#11--troubleshooting)
12. [Clean Up](#12--clean-up)
13. [Key Takeaways and Next Steps](#13--key-takeaways-and-next-steps)

---

## 1. 🎯 Objective

### The problem

Teams often push whatever image they just built straight to the registry that production pulls from. Nobody checks it for known vulnerabilities, and nobody records what is inside it.

### The solution

A pipeline where an image **earns** its way to production:

- 🏗️ **Build once** and push to a *staging* registry, tagged with the commit SHA
- 🛡️ **Scan** that exact image with Trivy and fail the run on fixable HIGH or CRITICAL findings
- 📦 **Record** what is inside it as CycloneDX and SPDX SBOMs, kept as build artifacts
- 🚀 **Promote** the same image (not a rebuild) into a separate *production* registry, only from `main`
- 🔑 **Authenticate with OIDC** using short-lived identity tokens from GitHub Actions

---

## 2. 🏗️ Architecture

![Azure Container Supply Chain Pipeline architecture](architecture.png)

### Pipeline flow

```mermaid
flowchart LR
    DEV["👩‍💻 Push / Pull request<br/>to main"] --> GH["GitHub Actions"]
    GH -. "OIDC token" .-> AAD["Entra ID<br/>federated credential"]

    subgraph STG["staging environment"]
        B["1 · Build and push<br/>demo-app:‹sha›<br/>demo-app:staging-latest"]
        S["2 · Trivy scan<br/>HIGH + CRITICAL gate"]
        M["3 · SBOMs<br/>CycloneDX + SPDX"]
    end

    ACRS[("acrstagingromy")]
    ACRP[("acrprodromy")]

    GH --> B --> ACRS
    B --> S
    B --> M
    ACRS -. "pull" .-> S
    ACRS -. "pull" .-> M

    S --> P
    M --> P
    subgraph PRD["production environment"]
        P["4 · Promote<br/>az acr import<br/>main + push only"]
    end
    ACRS -->|"import ‹sha› + latest"| P --> ACRP
```

### Azure resources

```
rg-container-pipeline-romy
├── acrstagingromy              Container Registry (Basic, admin disabled)
├── acrprodromy                 Container Registry (Basic, admin disabled)

Entra ID (managed by the AzureAD provider)
├── sp-acr-staging-romy         App registration + service principal
│   └── github-actions-staging  Federated credential (environment:staging)
└── sp-acr-prod-romy            App registration + service principal
    └── github-actions-production  Federated credential (environment:production)

RBAC
├── staging SP → AcrPush + AcrPull on acrstagingromy
└── prod SP    → AcrPush + Data Importer/Reader on acrprodromy
                 Data Importer/Reader on acrstagingromy (import source)
```

---

## 3. 🧠 Key Concepts

| Concept | Plain-English meaning |
|---|---|
| **Software supply chain** | Everything that touches your software between source code and running container: base image, dependencies, build, registry. |
| **Staging vs production registry** | Two separate registries so unverified images never sit where production pulls from. |
| **Trivy** | Open-source scanner that checks an image's OS packages and libraries for known CVEs. |
| **SBOM** | Software Bill of Materials: a machine-readable list of every component in an image. Lets you answer "are we affected?" the next time a CVE is announced. |
| **CycloneDX / SPDX** | The two widely used SBOM formats. Producing both avoids lock-in. |
| **OIDC federation** | GitHub issues a short-lived token per job; Azure trusts it because of a *federated identity credential*. |
| **Federated credential subject** | The claim Azure matches against, here `…:environment:staging` or `…:environment:production`, so each GitHub environment gets its own identity. |
| **`az acr import`** | Copies an image registry-to-registry inside Azure, so production receives the identical digest that was scanned. |
| **Immutable tag** | A tag that identifies exactly one build. Here, the commit SHA. |

---

## 4. 🧩 Design Decisions

| Decision | Reasoning | Trade-off |
|---|---|---|
| **Two registries (staging, prod)** | Production only ever holds images that passed the gates. | Two registries to pay for and manage. |
| **Promote with `az acr import`, not rebuild** | The scanned digest is the deployed digest. A rebuild could differ. | Production cannot pick up a base-image fix without a new build and scan. |
| **Tag with the commit SHA** | Every image traces back to a commit; `latest` and `staging-latest` are convenience tags only. | Tags are mutable in ACR unless you add a lock policy. |
| **OIDC federation** | Short-lived job tokens avoid long-lived credentials in the workflow. | Needs federated credentials and exact GitHub environment names. |
| **One identity per environment** | Staging cannot write to production; production cannot push from a PR. | More identities and role assignments. |
| **Federated subject built from numeric owner and repo IDs** | Tokens are tied to the repository itself, not a name that could be recreated by someone else after a rename or deletion. | The IDs are extra inputs (`github_organization_id`, `github_repository_id`). |
| **Least-privilege RBAC scoped to registries** | Role assignments sit on each registry, not the subscription. Prod gets read and import rights on staging only because `az acr import` needs them. | Five role assignments to reason about. |
| **ACR admin accounts disabled** | Forces Entra ID identities and RBAC. | Operators use Entra ID and scoped role assignments. |
| **Trivy `ignore-unfixed: true`** | Fails only on findings you can actually fix. | Unfixed HIGH/CRITICAL CVEs are not blocked; they still appear in the JSON report. |
| **Scan JSON kept 90 days, SBOMs 365 days** | Short-term triage evidence versus longer-term inventory. | Artifacts are stored in GitHub, not in Azure. |
| **PRs run build, scan, SBOM but never promote** | Contributors get fast feedback without touching production. | PRs still push an image to the staging registry. |
| **Non-root container with a health check** | Running as root in a container is a common CIS finding. | Writable paths must be owned by `appuser`. |

---

## 5. ✅ Prerequisites

- Azure subscription where you can create resource groups, registries, role assignments **and** Entra ID app registrations
- [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) signed in with `az login`
- [Terraform](https://developer.hashicorp.com/terraform/install)
- A GitHub repository with permission to create **environments** and **repository/environment variables**
- Git
- Docker (only to run the image locally)

```bash
az login
az account set --subscription "<subscription-id-or-name>"
terraform --version
```

---

## 6. 📁 Project Structure and Naming

```
Azure-Container-Supply-Chain-Pipeline/
├── .github/workflows/
│   └── container-pipeline.yml   # Build, scan, SBOM, promote
├── app/
│   ├── app.py                   # Flask service
│   ├── Dockerfile               # Non-root image with health check
│   └── requirements.txt         # Pinned dependencies
├── infra/
│   ├── providers.tf             # AzureRM + AzureAD providers
│   ├── variables.tf
│   ├── main.tf                  # Registries, identities, RBAC
│   ├── outputs.tf
│   └── terraform.tfvars         # Your values (not committed)
├── architecture.png
└── .trivyignore                 # Reviewed CVE exceptions (currently only a template)
```

### Variables

| Variable | Default | Purpose |
|---|---|---|
| `yourname` | none (required) | Lowercase, no spaces; keeps names unique |
| `github_repository` | none (required) | `OWNER/REPOSITORY` allowed to sign in |
| `github_organization_id` | none (required) | Numeric ID of the GitHub owner |
| `github_repository_id` | none (required) | Numeric ID of the repository |
| `location` | `eastus` | Azure region |
| `tags` | `project=container-pipeline`, `managed_by=terraform` | Applied to the resource group and registries |

Example `terraform.tfvars` (use your own values):

```hcl
yourname               = "romy"
github_repository      = "OWNER/REPOSITORY"
github_organization_id = "000000000"
github_repository_id   = "0000000000"
location               = "eastus"
```

> 💡 Find the two numeric IDs with `gh api users/<owner> --jq .id` and `gh api repos/<owner>/<repo> --jq .id`.

### Naming (with `yourname = "romy"`)

| Resource | Name |
|---|---|
| Resource group | `rg-container-pipeline-romy` |
| Staging registry | `acrstagingromy` |
| Production registry | `acrprodromy` |
| Staging app registration | `sp-acr-staging-romy` |
| Production app registration | `sp-acr-prod-romy` |
| Federated credentials | `github-actions-staging`, `github-actions-production` |
| Image | `demo-app` |

> 💡 Registry names must be globally unique, 5-50 characters, letters and numbers only.

### 🔐 Keep these out of Git

`.gitignore` already excludes `terraform.tfstate`, `terraform.tfstate.backup`, `.terraform/` and `*.tfvars`. Keep it that way because Terraform state can contain deployment metadata and resource identifiers.

---

## 7. 🧱 The Code

<details>
<summary><b>infra/providers.tf</b></summary>

```hcl
terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.0"
    }
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 2.0"
    }
  }
}

provider "azurerm" {
  features {}
}

provider "azuread" {}

data "azurerm_client_config" "current" {}
data "azuread_client_config" "current" {}
```

</details>

<details>
<summary><b>infra/variables.tf</b></summary>

```hcl
variable "yourname" {
  description = "Your name, lowercase, no spaces."
  type        = string
}

variable "github_repository" {
  description = "GitHub repository in OWNER/REPOSITORY format."
  type        = string
}

variable "github_organization_id" {
  type = string
}

variable "github_repository_id" {
  type = string
}

variable "location" {
  type    = string
  default = "eastus"
}

variable "tags" {
  type = map(string)
  default = {
    project    = "container-pipeline"
    managed_by = "terraform"
  }
}
```

</details>

<details>
<summary><b>infra/main.tf</b></summary>

```hcl
locals {
  github_oidc_subject_prefix = "repo:${replace(var.github_repository, "/", "@${var.github_organization_id}/")}@${var.github_repository_id}"
}

resource "azurerm_resource_group" "main" {
  name     = "rg-container-pipeline-${var.yourname}"
  location = var.location
  tags     = var.tags
}

resource "azurerm_container_registry" "staging" {
  name                = "acrstaging${var.yourname}"
  resource_group_name = azurerm_resource_group.main.name
  location            = var.location
  sku                 = "Basic"
  admin_enabled       = false
  tags                = var.tags
}

resource "azurerm_container_registry" "prod" {
  name                = "acrprod${var.yourname}"
  resource_group_name = azurerm_resource_group.main.name
  location            = var.location
  sku                 = "Basic"
  admin_enabled       = false
  tags                = var.tags
}

resource "azuread_application" "staging" {
  display_name = "sp-acr-staging-${var.yourname}"
  owners       = [data.azuread_client_config.current.object_id]
}

resource "azuread_service_principal" "staging" {
  client_id                    = azuread_application.staging.client_id
  app_role_assignment_required = false
  owners                       = [data.azuread_client_config.current.object_id]
}

resource "azuread_application_federated_identity_credential" "staging" {
  application_id = azuread_application.staging.id
  display_name   = "github-actions-staging"
  description    = "GitHub Actions OIDC for staging"
  audiences      = ["api://AzureADTokenExchange"]
  issuer         = "https://token.actions.githubusercontent.com"
  subject        = "${local.github_oidc_subject_prefix}:environment:staging"
}


resource "azurerm_role_assignment" "staging_push" {
  scope                = azurerm_container_registry.staging.id
  role_definition_name = "AcrPush"
  principal_id         = azuread_service_principal.staging.object_id
}

# Staging SP also needs AcrPull on staging so the scan job can pull the image back
resource "azurerm_role_assignment" "staging_pull" {
  scope                = azurerm_container_registry.staging.id
  role_definition_name = "AcrPull"
  principal_id         = azuread_service_principal.staging.object_id
}

resource "azuread_application" "prod" {
  display_name = "sp-acr-prod-${var.yourname}"
  owners       = [data.azuread_client_config.current.object_id]
}

resource "azuread_service_principal" "prod" {
  client_id                    = azuread_application.prod.client_id
  app_role_assignment_required = false
  owners                       = [data.azuread_client_config.current.object_id]
}

resource "azuread_application_federated_identity_credential" "prod" {
  application_id = azuread_application.prod.id
  display_name   = "github-actions-production"
  description    = "GitHub Actions OIDC for production"
  audiences      = ["api://AzureADTokenExchange"]
  issuer         = "https://token.actions.githubusercontent.com"
  subject        = "${local.github_oidc_subject_prefix}:environment:production"
}


resource "azurerm_role_assignment" "prod_push" {
  scope                = azurerm_container_registry.prod.id
  role_definition_name = "AcrPush"
  principal_id         = azuread_service_principal.prod.object_id
}

resource "azurerm_role_assignment" "prod_import" {
  scope                = azurerm_container_registry.prod.id
  role_definition_name = "Container Registry Data Importer and Data Reader"
  principal_id         = azuread_service_principal.prod.object_id
}

# Prod SP needs import and read access on staging for az acr import
resource "azurerm_role_assignment" "prod_staging_import" {
  scope                = azurerm_container_registry.staging.id
  role_definition_name = "Container Registry Data Importer and Data Reader"
  principal_id         = azuread_service_principal.prod.object_id
}
```

</details>

<details>
<summary><b>infra/outputs.tf</b></summary>

```hcl
output "staging_acr_name" {
  value = azurerm_container_registry.staging.name
}

output "prod_acr_name" {
  value = azurerm_container_registry.prod.name
}

output "staging_client_id" {
  value = azuread_application.staging.client_id
}


output "prod_client_id" {
  value = azuread_application.prod.client_id
}


output "tenant_id" {
  value = data.azurerm_client_config.current.tenant_id
}

output "subscription_id" {
  value = data.azurerm_client_config.current.subscription_id
}
```

</details>

<details>
<summary><b>app/app.py</b></summary>

```python
from flask import Flask, jsonify  # pyright: ignore[reportMissingImports]

app = Flask(__name__)

@app.route("/")
def health():
    return jsonify({"status": "healthy", "service": "container-pipeline-demo"})

@app.route("/version")
def version():
    return jsonify({"version": "1.0.0"})

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)
```

</details>

<details>
<summary><b>app/Dockerfile</b></summary>

```dockerfile
# Use a specific version tag — never use :latest in production images
# Pin to a digest for full reproducibility in a real pipeline
FROM python:3.12-slim

# Metadata labels — useful for image provenance and scanning
LABEL org.opencontainers.image.source="https://github.com/your-org/container-pipeline"
LABEL org.opencontainers.image.description="Container pipeline demo application"

# Set working directory
WORKDIR /app

# Install dependencies as a separate layer for cache efficiency
COPY app/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Copy application code
COPY app/ .

# Create a non-root user — running as root inside a container is a CIS finding
RUN addgroup --system appgroup && \
    adduser --system --ingroup appgroup appuser

# Change ownership of the app directory to the non-root user
RUN chown -R appuser:appgroup /app

# Switch to non-root user
USER appuser

# Expose the application port
EXPOSE 8080

# Health check — used by container orchestrators to determine readiness
HEALTHCHECK --interval=30s --timeout=5s --start-period=5s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://localhost:8080/')"

CMD ["python", "app.py"]
```

</details>

<details>
<summary><b>.github/workflows/container-pipeline.yml</b></summary>

```yaml
name: Container Image Pipeline

on:
  push:
    branches: [main]
    paths:
      - 'app/**'
      - 'Dockerfile'
      - 'requirements.txt'
  pull_request:
    branches: [main]
  workflow_dispatch:

env:
  IMAGE_NAME: demo-app

permissions:
  contents: read
  id-token: write

jobs:
  build:
    name: Build and Push to Staging
    runs-on: ubuntu-latest
    environment:
      name: staging
    outputs:
      image-tag: ${{ steps.meta.outputs.tags }}
      image-digest: ${{ steps.build.outputs.digest }}

    steps:
      - name: Checkout
        uses: actions/checkout@v4

      - name: Login to Staging ACR
        uses: azure/login@v2
        with:
          client-id:       ${{ vars.STAGING_CLIENT_ID }}
          tenant-id:       ${{ vars.AZURE_TENANT_ID }}
          subscription-id: ${{ vars.AZURE_SUBSCRIPTION_ID }}

      - name: Authenticate Docker to Staging ACR
        run: az acr login --name ${{ vars.STAGING_ACR_NAME }}

      - name: Generate image metadata
        id: meta
        run: |
          echo "tags=${{ vars.STAGING_ACR_NAME }}.azurecr.io/${{ env.IMAGE_NAME }}:${{ github.sha }}" >> $GITHUB_OUTPUT

      - name: Build and push to staging
        id: build
        uses: docker/build-push-action@v5
        with:
          context: .
          file: ./app/Dockerfile
          push: true
          tags: |
            ${{ vars.STAGING_ACR_NAME }}.azurecr.io/${{ env.IMAGE_NAME }}:${{ github.sha }}
            ${{ vars.STAGING_ACR_NAME }}.azurecr.io/${{ env.IMAGE_NAME }}:staging-latest
          labels: |
            org.opencontainers.image.revision=${{ github.sha }}
            org.opencontainers.image.created=${{ github.event.repository.updated_at }}
  scan:
    name: Vulnerability Scan
    runs-on: ubuntu-latest
    environment: staging
    needs: build

    steps:
      - name: Checkout
        uses: actions/checkout@v4

      - name: Login to Staging ACR
        uses: azure/login@v2
        with:
          client-id:       ${{ vars.STAGING_CLIENT_ID }}
          tenant-id:       ${{ vars.AZURE_TENANT_ID }}
          subscription-id: ${{ vars.AZURE_SUBSCRIPTION_ID }}

      - name: Authenticate Docker to Staging ACR
        run: az acr login --name ${{ vars.STAGING_ACR_NAME }}

      - name: Run Trivy vulnerability scan
        uses: aquasecurity/trivy-action@master
        with:
          image-ref: ${{ vars.STAGING_ACR_NAME }}.azurecr.io/${{ env.IMAGE_NAME }}:${{ github.sha }}
          format: table
          exit-code: '1'
          ignore-unfixed: true
          severity: CRITICAL,HIGH
          trivyignores: .trivyignore

      - name: Run Trivy scan — JSON output for artifact
        if: always()
        uses: aquasecurity/trivy-action@master
        with:
          image-ref: ${{ vars.STAGING_ACR_NAME }}.azurecr.io/${{ env.IMAGE_NAME }}:${{ github.sha }}
          format: json
          output: trivy-results.json
          ignore-unfixed: true
          severity: CRITICAL,HIGH

      - name: Upload Trivy scan results
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: trivy-results-${{ github.sha }}
          path: trivy-results.json
          retention-days: 90
  sbom:
    name: Generate SBOM
    runs-on: ubuntu-latest
    environment: staging
    needs: build

    steps:
      - name: Login to Staging ACR
        uses: azure/login@v2
        with:
          client-id:       ${{ vars.STAGING_CLIENT_ID }}
          tenant-id:       ${{ vars.AZURE_TENANT_ID }}
          subscription-id: ${{ vars.AZURE_SUBSCRIPTION_ID }}

      - name: Authenticate Docker to Staging ACR
        run: az acr login --name ${{ vars.STAGING_ACR_NAME }}

      - name: Generate SBOM (CycloneDX format)
        uses: aquasecurity/trivy-action@master
        with:
          image-ref: ${{ vars.STAGING_ACR_NAME }}.azurecr.io/${{ env.IMAGE_NAME }}:${{ github.sha }}
          format: cyclonedx
          output: sbom-cyclonedx.json

      - name: Generate SBOM (SPDX format)
        uses: aquasecurity/trivy-action@master
        with:
          image-ref: ${{ vars.STAGING_ACR_NAME }}.azurecr.io/${{ env.IMAGE_NAME }}:${{ github.sha }}
          format: spdx-json
          output: sbom-spdx.json

      - name: Upload SBOMs
        uses: actions/upload-artifact@v4
        with:
          name: sbom-${{ github.sha }}
          path: |
            sbom-cyclonedx.json
            sbom-spdx.json
          retention-days: 365
  promote:
    name: Promote to Production
    runs-on: ubuntu-latest
    environment: production
    needs: [scan, sbom]
    if: github.ref == 'refs/heads/main' && github.event_name == 'push'

    steps:
      - name: Login to Production ACR
        uses: azure/login@v2
        with:
          client-id:       ${{ vars.PROD_CLIENT_ID }}
          tenant-id:       ${{ vars.AZURE_TENANT_ID }}
          subscription-id: ${{ vars.AZURE_SUBSCRIPTION_ID }}

      - name: Promote image to production ACR
        env:
          PROD_ACR_NAME: ${{ vars.PROD_ACR_NAME }}
          STAGING_ACR_NAME: ${{ vars.STAGING_ACR_NAME }}
        run: |
          SOURCE_REGISTRY_ID=$(az acr show \
            --name "$STAGING_ACR_NAME" \
            --output tsv \
            --query id)

          az acr import \
            --name "$PROD_ACR_NAME" \
            --source "${{ env.IMAGE_NAME }}:${{ github.sha }}" \
            --registry "$SOURCE_REGISTRY_ID" \
            --image ${{ env.IMAGE_NAME }}:${{ github.sha }} \
            --image ${{ env.IMAGE_NAME }}:latest \
            --force

      - name: Confirm production image
        run: |
          echo "Image promoted to production:"
          az acr repository show-tags \
            --name ${{ vars.PROD_ACR_NAME }} \
            --repository ${{ env.IMAGE_NAME }} \
            --output table
```

</details>

### Notes on the code

- **Federated subject:** `main.tf` builds `repo:<owner>@<owner-id>/<repo>@<repo-id>:environment:<env>`. The GitHub environment names must be exactly `staging` and `production`, or Azure rejects the token.
- **Why `staging_pull`:** the scan job pulls the image back out of staging, so the staging identity needs `AcrPull` as well as `AcrPush`.
- **Why `prod_staging_import`:** `az acr import` reads from the source registry using the caller's identity, so the production identity needs read and import rights on **staging**.
- **GitHub configuration values:** The workflow reads the Azure application client IDs, tenant and subscription IDs, and ACR names from GitHub variables. OIDC supplies the short-lived sign-in token at runtime.

---

## 8. 🚀 Deployment

### Step 1: Provision Azure

```bash
cd infra
terraform init
terraform validate
terraform plan
terraform apply
```

Expect **14 resources to add**. Review the plan before approving.

### Step 2: Create the GitHub environments

In the repository: **Settings → Environments** → create **`staging`** and **`production`**. Production is a good place to require a reviewer.

> ⚠️ If you require a reviewer on `production` and enable *prevent self-review* with no second reviewer, the promote job can never be approved.

### Step 3: Configure GitHub variables

Get the values from Terraform:

```bash
terraform output staging_acr_name
terraform output prod_acr_name
terraform output tenant_id
terraform output subscription_id
terraform output -raw staging_client_id
terraform output -raw prod_client_id
```

| Variable | Used by |
|---|---|
| `AZURE_TENANT_ID` | All logins |
| `AZURE_SUBSCRIPTION_ID` | All logins |
| `STAGING_CLIENT_ID` | build, scan, sbom |
| `STAGING_ACR_NAME` | build, scan, sbom, promote (import source) |
| `PROD_CLIENT_ID` | promote |
| `PROD_ACR_NAME` | promote |

> These values identify the Azure tenant, subscription, applications, and registries. Add them as repository or environment **variables**; they are not credentials.

### Step 4: Run it locally (optional)

```bash
docker build -f app/Dockerfile -t demo-app:local .
docker run --rm -p 8080:8080 demo-app:local

curl http://localhost:8080/
curl http://localhost:8080/version
```

Run the build from the **repository root**: the Dockerfile's `COPY` paths are relative to that build context.

---

## 9. ⚙️ How the Pipeline Runs

| Trigger | What happens |
|---|---|
| **Pull request to `main`** | build → scan + SBOM. Promotion is skipped. |
| **Push to `main`** that changes `app/**` | build → scan + SBOM → **promote** |
| **Manual (`workflow_dispatch`)** | build → scan + SBOM. Promotion runs only for a push event, so a manual run does not promote. |

### 1. Build and push to staging

Logs in with OIDC as the staging identity, runs `az acr login`, and builds `app/Dockerfile`. Pushes:

```text
<staging-acr>.azurecr.io/demo-app:<commit-sha>
<staging-acr>.azurecr.io/demo-app:staging-latest
```

### 2. Vulnerability scan

Pulls the SHA-tagged image and runs Trivy for `CRITICAL,HIGH`, ignoring unfixed findings. A finding fails the job (`exit-code: 1`). A JSON report is always uploaded (90 days).

### 3. SBOM generation

Generates `sbom-cyclonedx.json` and `sbom-spdx.json` for the same image and uploads them (365 days).

### 4. Promote to production

Runs only on a push to `main`, after **both** scan and SBOM succeed. It looks up the staging registry's resource ID, then imports the image into production:

```text
<prod-acr>.azurecr.io/demo-app:<commit-sha>
<prod-acr>.azurecr.io/demo-app:latest
```

It finishes by listing the repository's tags in production.

---

## 10. 🔍 Validation

| Check | How |
|---|---|
| Terraform is valid | `terraform validate` in `infra/` |
| App responds | `curl http://localhost:8080/` returns `{"service":"container-pipeline-demo","status":"healthy"}` and `/version` returns `{"version":"1.0.0"}` |
| Image reached staging | `az acr repository show-tags --name <staging-acr> --repository demo-app --output table` |
| Scan gate works | The **Vulnerability Scan** job passes, and the `trivy-results-<sha>` artifact is attached to the run |
| SBOMs produced | The `sbom-<sha>` artifact contains both JSON files |
| Promotion worked | The last step of the **Promote to Production** job lists `<sha>` and `latest` in production |
| Production matches staging | Compare digests: `az acr repository show --name <acr> --image demo-app:<sha> --query digest` for each registry |

### Result recorded so far

A pull-request run completed with **Build and Push to Staging**, **Vulnerability Scan** and **Generate SBOM** passing, both artifacts uploaded, and **Promote to Production** skipped as designed.

> A successful promotion run from a push to `main` is not recorded in this write-up. Confirm it from the Actions tab and add the result here.

---

## 11. 🛠️ Troubleshooting

Problems that came up while building this pipeline:

| Symptom | Cause | Fix |
|---|---|---|
| Azure login rejects the token (`AADSTS70021`, no matching federated identity) | The credential subject does not match the token | Check the environment names are exactly `staging` / `production`, and that the owner and repository IDs in `terraform.tfvars` are the numeric IDs |
| `azure/login` cannot authenticate | The workflow is missing an OIDC permission or a required GitHub variable | Confirm `id-token: write` is present and that the client, tenant, and subscription variables match Terraform outputs |
| `sudo: apt-key: command not found` | `apt-key` was removed from current GitHub runners | Do not add the Trivy APT repo by hand; use `aquasecurity/trivy-action` |
| Scan job cannot pull the image | Each job runs on a fresh runner with no login | Log in and run `az acr login` again inside the scan job, and give the staging identity `AcrPull` |
| Trivy cannot find `.trivyignore` in the scan job | The scan runs on a fresh runner without the repo | Add an `actions/checkout` step to that job |
| `az acr import` is denied | The production identity cannot read the staging registry | Grant it `Container Registry Data Importer and Data Reader` on staging (`prod_staging_import`) |
| Terraform warns that `application_id` is deprecated on `azuread_service_principal` | Argument was renamed | Use `client_id`; the federated credential's `application_id` stays as is |
| `Dockerfile` can't find `requirements.txt` | Build context is not the repo root | Run `docker build -f app/Dockerfile .` from the repository root |
| Promote job never runs | The condition requires a push to `main` | Merge the PR; pull requests and manual runs skip promotion |
| Promote job waits forever | Production environment requires a reviewer you cannot be | Approve it as a reviewer, or adjust the environment's protection rules |

---

## 12. 🧹 Clean Up

```bash
cd infra
terraform destroy
```

- Deleting the registries **also deletes every image in them**.
- Destroy removes the app registrations, service principals, federated credentials and role assignments as well.
- GitHub environments, variables and workflow artifacts are **not** touched by Terraform. Remove them from the repository settings if you no longer need them.
- Delete local Terraform state and backup files after the destroy if they are no longer needed.

### 💰 What costs money

| Item | Why |
|---|---|
| Two Basic-tier container registries | Billed per day while they exist (roughly $5/month each at the time of writing; check the Azure pricing page) |
| Image storage | Included in Basic up to its storage allowance |
| GitHub Actions minutes | Free tier for public repositories; limits apply to private ones |

Entra ID app registrations, service principals and federated credentials are free.

---

## 13. 🏁 Key Takeaways and Next Steps

### What this lab demonstrates

- ✅ A two-registry promotion model where production only receives verified images
- ✅ CI to Azure with OIDC and one identity per environment
- ✅ Vulnerability gating and SBOM generation built into the pipeline
- ✅ Registry-scoped, least-privilege RBAC created entirely in Terraform
- ✅ Image provenance through commit-SHA tags and identical-digest promotion

### Known limitations

- The repository builds, verifies and promotes images only. It does **not** deploy a workload to a runtime such as Container Apps or AKS.
- The base image is pinned by tag (`python:3.12-slim`), not by digest.
- The Dockerfile's `org.opencontainers.image.source` label still holds the placeholder `https://github.com/your-org/container-pipeline`.
- `.trivyignore` is only a template; there are no reviewed exceptions.
- The workflow's `push` path filter also lists `Dockerfile` and `requirements.txt` at the repository root, which do not exist (the files live in `app/`). Only `app/**` currently matters.
- `gunicorn` is pinned in `requirements.txt`, but the container starts the Flask development server (`python app.py`).
- Trivy actions use `@master`, which is not a pinned version.
- Terraform state is stored locally.

### Planned enhancements

- 📌 Pin the base image by digest and pin GitHub Actions to a release tag or commit SHA
- ✍️ Sign images (Cosign or Notation) and verify the signature before promotion
- 🧊 Enable ACR content trust or tag locking on production
- 🚢 Deploy the promoted image to Azure Container Apps
- ☁️ Move Terraform state to an Azure Storage backend with locking
- 🏭 Run the app with gunicorn instead of the Flask development server
