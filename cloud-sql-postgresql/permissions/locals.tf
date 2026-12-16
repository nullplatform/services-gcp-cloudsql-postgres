locals {
  server = data.terraform_remote_state.deployment.outputs

  # access_level -> privileges per object type, all on the public schema.
  #
  # read        browse
  # read-write  browse and change rows, never the shape of the schema
  # admin       everything, plus CREATE on the database and the public schema
  #             so an application can run its own migrations (Flyway creates
  #             its history table and, for this service's first consumer, a
  #             schema of its own)
  access_matrix = {
    "read" = {
      database = ["CONNECT"]
      schema   = ["USAGE"]
      table    = ["SELECT"]
      sequence = ["SELECT"]
    }
    "read-write" = {
      database = ["CONNECT", "TEMPORARY"]
      schema   = ["USAGE"]
      table    = ["SELECT", "INSERT", "UPDATE", "DELETE"]
      sequence = ["SELECT", "USAGE", "UPDATE"]
    }
    "admin" = {
      database = ["CONNECT", "CREATE", "TEMPORARY"]
      schema   = ["USAGE", "CREATE"]
      table    = ["ALL"]
      sequence = ["ALL"]
    }
  }

  grants = local.access_matrix[var.access_level]

  jdbc_url = "jdbc:postgresql://${local.server.hostname}:${local.server.port}/${local.server.database_name}?sslmode=require"

  # The same database as a libpq URI, credentials included, for clients that
  # take one string and do not speak JDBC (psql, Python). Node's pg uses
  # postgres_url_node below. The password is alphanumeric
  # (random_password.link), so it needs no escaping; urlencode covers most
  # characters if the generator ever changes, though it writes a space as "+".
  postgres_url = "postgresql://${urlencode(postgresql_role.link.name)}:${urlencode(random_password.link.result)}@${local.server.hostname}:${local.server.port}/${local.server.database_name}?sslmode=require"

  # The same URL for Node's pg. pg-connection-string 2.x reads sslmode=require
  # as verify-full, and the instance's certificate cannot be verified against
  # its private IP; uselibpqcompat=true gives require its libpq meaning
  # (encrypted, certificate not verified), as for every other client. libpq
  # refuses the extra parameter, so it stays out of postgres_url.
  postgres_url_node = "${local.postgres_url}&uselibpqcompat=true"
}
