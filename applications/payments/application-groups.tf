# Instance names are literal strings: the ApplicationInstances live in the
# platform/ state, which this module has no access to.

resource "conduktor_console_application_group_v1" "payments_dev_ui_permissions" {
  name        = "payments-dev-ui-permissions"
  application = "payments"

  spec = {
    display_name = "Payments Developers"
    description  = "Payments developers get full access to payments resources in dev environment"

    members         = [] # Use external_groups for IdP-managed membership
    external_groups = ["payments-devs"]

    permissions = [
      {
        app_instance  = "payments-dev"
        resource_type = "TOPIC"
        pattern_type  = "LITERAL"
        # '*' is scoped to what this application instance owns
        name = "*"
        permissions = [
          "topicViewConfig",
          "topicConsume",
          "topicProduce",
          "topicEditConfig",
          "topicCreate",
          "topicDelete",
        ]
      },
    ]
  }
}

# Grant the support team permission to read prod data in the UI.
# appgroup-restrictions caps prod topic permissions at consume / view config /
# manage data quality -- adding topicProduce here is rejected at apply time.
resource "conduktor_console_application_group_v1" "payments_prod_readers" {
  name        = "payments-prod-readers"
  application = "payments"

  spec = {
    display_name = "Payments Prod Readers"
    description  = "Read-only access to payments production topics"

    members         = []
    external_groups = ["support-team"]

    permissions = [
      {
        app_instance  = "payments-prod"
        resource_type = "TOPIC"
        pattern_type  = "LITERAL"
        name          = "*"
        permissions = [
          "topicViewConfig",
          "topicConsume",
        ]
      },
    ]
  }
}
