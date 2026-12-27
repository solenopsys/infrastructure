// Object definitions for the Behemoth table operations.
export const plans = {
  "createClient": {
    "kind": "insert",
    "table": "clients",
    "fields": [
      "id",
      "name"
    ]
  },
  "createContact": {
    "kind": "insert",
    "table": "contacts",
    "fields": [
      "id",
      "clientId",
      "type",
      "value"
    ]
  },
  "getClient": {
    "kind": "select",
    "table": "clients",
    "filter": "id",
    "order": [],
    "join": ""
  },
  "getContact": {
    "kind": "select",
    "table": "contacts",
    "filter": "id",
    "order": [],
    "join": ""
  },
  "listClients": {
    "kind": "select",
    "table": "clients",
    "filter": "",
    "order": [
      "name",
      "id"
    ],
    "join": ""
  },
  "listContacts": {
    "kind": "select",
    "table": "contacts",
    "filter": "clientId",
    "order": [
      "id"
    ],
    "join": ""
  },
  "joinContacts": {
    "kind": "select",
    "table": "contacts",
    "filter": "clientId",
    "order": [
      "id"
    ],
    "join": "clients"
  },
  "updateClient": {
    "kind": "update",
    "table": "clients",
    "filter": "id",
    "fields": [
      "name"
    ]
  },
  "updateType": {
    "kind": "update",
    "table": "contacts",
    "filter": "id",
    "fields": [
      "type"
    ]
  },
  "updateValue": {
    "kind": "update",
    "table": "contacts",
    "filter": "id",
    "fields": [
      "value"
    ]
  },
  "updateContact": {
    "kind": "update",
    "table": "contacts",
    "filter": "id",
    "fields": [
      "type",
      "value"
    ]
  },
  "deleteClient": {
    "kind": "delete",
    "table": "clients",
    "filter": "id"
  },
  "deleteContact": {
    "kind": "delete",
    "table": "contacts",
    "filter": "id"
  },
  "countClients": {
    "kind": "count",
    "table": "clients",
    "filter": "",
    "order": [],
    "join": ""
  },
  "countContacts": {
    "kind": "count",
    "table": "contacts",
    "filter": "",
    "order": [],
    "join": ""
  },
  "migrate": {
    "kind": "create",
    "tables": [
      {
        "name": "clients",
        "fields": [
          "id",
          "name"
        ],
        "indexes": [
          {
            "name": "clients_name_idx",
            "fields": [
              "name",
              "id"
            ]
          }
        ]
      },
      {
        "name": "contacts",
        "fields": [
          "id",
          "clientId",
          "type",
          "value"
        ],
        "indexes": [
          {
            "name": "contacts_client_id_idx",
            "fields": [
              "clientId",
              "id"
            ]
          }
        ],
        "reference": {
          "field": "clientId",
          "parent": "clients"
        }
      }
    ]
  }
};
