// flows_cred.json ne contient que des ${VARIABLE} : pas de chiffrement nécessaire
module.exports = {
    flowFile: "flows.json",
    credentialSecret: false,
    flowFilePretty: true,
    uiPort: process.env.PORT || 1880,
    logging: { console: { level: "info", metrics: false, audit: false } },
    functionGlobalContext: {}
};
