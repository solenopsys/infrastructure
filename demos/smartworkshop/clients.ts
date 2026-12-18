import type { Definition } from "../../services/nrpc";
export const service: Definition = {
	migrations: [
		(t) => {
			t.clients = [];
			t.contacts = [];
		},
	],
	run: (tx, m, a) => {
		const id = a[0],
			p = a[1];
		if (m === "createClient" && id.name) return tx.insert("clients", id);
		if (m === "listClients") return tx.rows("clients");
		if (m === "getClient") return tx.find("clients", id);
		if (m === "updateClient") return tx.patch("clients", id, { name: p });
		if (m === "deleteClient") {
			if (tx.rows("contacts").some((c) => c.clientId === id)) throw "conflict";
			return tx.remove("clients", id);
		}
		if (m === "createContact") {
			if (!tx.find("clients", id.clientId)) throw "not_found";
			return tx.insert("contacts", id);
		}
		if (m === "listContacts")
			return tx.rows("contacts").filter((c) => c.clientId === id);
		if (m === "getContact") return tx.find("contacts", id);
		if (m === "deleteContact") return tx.remove("contacts", id);
		if (m === "updateContact" && !p.clientId)
			return tx.patch("contacts", id, p);
		throw "unknown_method";
	},
};
