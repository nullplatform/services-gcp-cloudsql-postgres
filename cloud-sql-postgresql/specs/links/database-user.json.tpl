{
  "name": "Database User",
  "slug": "database-user",
  "unique": false,
  "assignable_to": "any",
  "use_default_actions": true,
  "selectors": {
    "category": "Database",
    "imported": false,
    "provider": "GCP",
    "sub_category": "Relational Database"
  },
  "attributes": {
    "schema": {
      "type": "object",
      "$schema": "http://json-schema.org/draft-07/schema#",
      "required": [],
      "properties": {
        "access_level": {
          "type": "string",
          "title": "Access Level",
          "default": "admin",
          "enum": ["read", "read-write", "admin"],
          "description": "read grants SELECT on the public schema; read-write adds INSERT, UPDATE and DELETE; admin also grants CREATE on the database and the public schema, which an application that runs its own migrations (Flyway, Liquibase, Prisma) needs.",
          "editableOn": ["create", "update"],
          "order": 1
        },
        "username": {
          "type": "string",
          "title": "Username",
          "export": { "type": "environment_variable", "target": "DATABASE_USER", "secret": false },
          "visibleOn": ["read"],
          "editableOn": [],
          "description": "PostgreSQL role created for this link (auto-populated, delivered as DATABASE_USER)",
          "order": 2
        },
        "password": {
          "type": "string",
          "title": "Password",
          "export": { "type": "environment_variable", "target": "DATABASE_PASSWORD", "secret": true },
          "visibleOn": ["read"],
          "editableOn": [],
          "description": "Password of the link's role (auto-populated, delivered as the secret env var DATABASE_PASSWORD)",
          "order": 3
        },
        "jdbc_url": {
          "type": "string",
          "title": "JDBC URL",
          "export": { "type": "environment_variable", "target": "DATABASE_URL", "secret": false },
          "visibleOn": ["read"],
          "editableOn": [],
          "description": "jdbc:postgresql://<host>:<port>/<database>?sslmode=require, without credentials (auto-populated, delivered as DATABASE_URL)",
          "order": 4
        },
        "postgres_url": {
          "type": "string",
          "title": "PostgreSQL URL",
          "export": {
            "type": "environment_variable",
            "target": "DATABASE_POSTGRES_URL",
            "secret": true
          },
          "visibleOn": [
            "read"
          ],
          "editableOn": [],
          "description": "postgresql://<user>:<password>@<host>:<port>/<database>?sslmode=require, for drivers that do not take JDBC (auto-populated, delivered as the secret env var DATABASE_POSTGRES_URL)",
          "order": 5
        },
        "postgres_url_node": {
          "type": "string",
          "title": "PostgreSQL URL for Node",
          "export": {
            "type": "environment_variable",
            "target": "DATABASE_POSTGRES_URL_NODE",
            "secret": true
          },
          "visibleOn": [
            "read"
          ],
          "editableOn": [],
          "description": "The PostgreSQL URL for Node's pg (8.15 or later), which needs uselibpqcompat=true to read sslmode=require as other clients do (auto-populated, delivered as the secret env var DATABASE_POSTGRES_URL_NODE)",
          "order": 6
        }
      }
    },
    "values": {}
  }
}
