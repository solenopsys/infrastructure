CREATE TABLE clients (
 id TEXT PRIMARY KEY,
 name TEXT NOT NULL
);
CREATE INDEX clients_name_idx ON clients(name, id);
CREATE TABLE contacts (
 id TEXT PRIMARY KEY,
 clientId TEXT NOT NULL REFERENCES clients(id) ON DELETE CASCADE,
 type TEXT NOT NULL,
 value TEXT NOT NULL
);
CREATE INDEX contacts_client_id_idx ON contacts(clientId, id);

-- name: createClient
INSERT INTO clients (id, name) VALUES (?, ?);
-- name: createContact
INSERT INTO contacts (id, clientId, type, value) VALUES (?, ?, ?, ?);
-- name: getClient
SELECT * FROM clients WHERE id = ?;
-- name: getContact
SELECT * FROM contacts WHERE id = ?;
-- name: listClients
SELECT * FROM clients ORDER BY name, id LIMIT ? OFFSET ?;
-- name: listContacts
SELECT * FROM contacts WHERE clientId = ? ORDER BY id LIMIT ? OFFSET ?;
-- name: joinContacts
SELECT * FROM contacts JOIN clients ON contacts.clientId = clients.id WHERE clientId = ? ORDER BY id LIMIT ? OFFSET ?;
-- name: updateClient
UPDATE clients SET name = ? WHERE id = ?;
-- name: updateType
UPDATE contacts SET type = ? WHERE id = ?;
-- name: updateValue
UPDATE contacts SET value = ? WHERE id = ?;
-- name: updateContact
UPDATE contacts SET type = ?, value = ? WHERE id = ?;
-- name: deleteClient
DELETE FROM clients WHERE id = ?;
-- name: deleteContact
DELETE FROM contacts WHERE id = ?;
-- name: countClients
SELECT COUNT(*) FROM clients;
-- name: countContacts
SELECT COUNT(*) FROM contacts;
