# Stop an apply while commits still wait to go live. Terraform and OpenTofu; nothing is deployed.
terraform {
  required_version = ">= 1.4"
  required_providers {
    external = { source = "hashicorp/external" }
  }
}

data "external" "waiting" {
  program = ["bash", "${path.module}/deploys-waiting.sh"]
}

resource "terraform_data" "nothing_waits" {
  lifecycle {
    precondition {
      condition     = data.external.waiting.result.count == "0"
      error_message = "Not live yet: ${data.external.waiting.result.names}. Deploy them first (deploys deploy-changed)."
    }
  }
}
