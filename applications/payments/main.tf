terraform {
  required_version = ">= 1.10"

  required_providers {
    conduktor = {
      source  = "conduktor/conduktor"
      version = "~> 1.5"
    }
  }

  backend "s3" {
    use_lockfile = true
  }
}

# Applied with the application's application API key (CDK_API_KEY), not an
# instance key. An ApplicationGroup can grant permissions on any instance of
# its application, so it lives in this application-level root module.
# See https://docs.conduktor.io/guide/tutorials/secure-application-groups
provider "conduktor" {
  mode = "console"
}
