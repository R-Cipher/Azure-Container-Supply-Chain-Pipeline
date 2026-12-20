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