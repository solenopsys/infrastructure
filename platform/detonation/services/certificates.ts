// Gate adaptation of integration/bl/certificates. Each zRun invocation yields
// one operation. Only opaque key handles cross the service boundary.
const r = JSON.parse(__host(""));
const s = r.state || {};
const result = r.result || {};

function call(service, method, payload) {
    s.step = method;
    return {service, method, payload, state:s};
}

function fail(reason) {
    if (s.challenge) {
        s.failure = reason;
        return removeChallenge();
    }
    return {error:reason};
}

function removeChallenge() {
    const challenge = s.challenge;
    s.challenge = null;
    return call("gate", "challenge.remove", {token:challenge.token});
}

function nextAuthorization() {
    if (s.index >= s.order.authorizations.length) {
        return call("certificates", "key.generateAndCreateCsr", {name:s.name, domains:s.domains});
    }
    const auth = s.order.authorizations[s.index];
    if (auth.status === "valid") {
        s.index = s.index + 1;
        return nextAuthorization();
    }
    for (let i = 0; i < auth.challenges.length; i++) {
        const challenge = auth.challenges[i];
        if (challenge.type === "http-01") {
            s.challenge = challenge;
            s.polls = 0;
            return call("gate", "challenge.publish", challenge);
        }
    }
    return fail("missing_http01");
}

function poll(method, url) {
    if (s.polls >= 90) return fail("timeout");
    s.polls = s.polls + 1;
    const action = call("acme", method, {url, keyId:s.keyId});
    action.delay = 2000;
    return action;
}

function issueCertificate() {
    if (r.error) return fail(r.error);
    if (!s.step) {
        if (!r.domains || !r.domains.length || !r.email || !r.email.trim()) return fail("invalid_request");
        if (r.challenge && r.challenge !== "http-01") return fail("unsupported_challenge");
        s.domains = [];
        for (let i = 0; i < r.domains.length; i++) {
            let domain = r.domains[i].trim().toLowerCase();
            if (domain.slice(-1) === ".") domain = domain.slice(0, -1);
            if (!domain || domain.indexOf("/") >= 0 || domain.indexOf(":") >= 0 || domain.indexOf("*") >= 0) return fail("invalid_domain");
            let duplicate = false;
            for (let j = 0; j < s.domains.length; j++) {
                if (s.domains[j] === domain) duplicate = true;
            }
            if (!duplicate) s.domains.push(domain);
        }
        s.name = r.certificateName || s.domains[0];
        s.email = r.email.trim();
        s.keyId = r.accountKeyId || "gate-default";
        s.directory = r.directoryUrl || "https://acme-v02.api.letsencrypt.org/directory";
        return call("acme", "directory", {url:s.directory});
    }
    if (s.step === "directory") {
        s.newOrder = result.newOrder;
        return call("acme", "account.ensure", {directoryUrl:s.directory, email:s.email, keyId:s.keyId});
    }
    if (s.step === "account.ensure") {
        s.keyId = result.keyId;
        return call("acme", "order.create", {directoryUrl:s.directory, newOrderUrl:s.newOrder, domains:s.domains, keyId:s.keyId});
    }
    if (s.step === "order.create") {
        s.order = result;
        s.index = 0;
        return nextAuthorization();
    }
    if (s.step === "challenge.publish") return call("acme", "challenge.respond", {url:s.challenge.url, keyId:s.keyId});
    if (s.step === "challenge.respond" || s.step === "authorization.poll") {
        if (result.status === "invalid" || result.status === "deactivated" || result.status === "revoked") return fail("authorization_failed");
        if (s.step === "authorization.poll" && result.status === "valid") return removeChallenge();
        return poll("authorization.poll", s.order.authorizations[s.index].url);
    }
    if (s.step === "challenge.remove") {
        if (s.failure) return fail(s.failure);
        s.index = s.index + 1;
        return nextAuthorization();
    }
    if (s.step === "key.generateAndCreateCsr") {
        if (!result.keyHandle || !result.csr) return fail("invalid_csr");
        s.keyHandle = result.keyHandle;
        s.polls = 0;
        return call("acme", "order.finalize", {url:s.order.finalizeUrl, keyId:s.keyId, csr:result.csr});
    }
    if (s.step === "order.finalize" || s.step === "order.poll") {
        if (result.status === "invalid" || result.status === "revoked" || result.status === "deactivated") return fail("order_failed");
        if (result.status !== "valid") return poll("order.poll", s.order.url);
        const url = result.certificateUrl || result.certificate || result.url;
        if (!url) return fail("missing_certificate_url");
        return call("acme", "certificate.download", {url, keyId:s.keyId});
    }
    if (s.step === "certificate.download") {
        if (!result.certificate) return fail("missing_certificate");
        return call("certificates", "install", {name:s.name, domains:s.domains, certificate:result.certificate, keyHandle:s.keyHandle});
    }
    if (s.step === "install" && result.installed === true) return {reply:{status:"issued", domains:s.domains, certificateName:s.name}};
    return fail("installation_failed");
}

JSON.stringify(issueCertificate());
