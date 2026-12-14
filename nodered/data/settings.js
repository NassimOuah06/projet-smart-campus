// Configuration Node-RED versionnée (Smart Campus).
// Les identifiants des nœuds (MQTT, InfluxDB) sont lus dans flows_cred.json,
// qui ne contient que des références ${VARIABLE} vers l'environnement du
// conteneur : aucun secret n'est versionné. Le chiffrement est donc désactivé.
module.exports = {
    flowFile: "flows.json",
    credentialSecret: false,
    flowFilePretty: true,
    uiPort: process.env.PORT || 1880,
    // Éditeur protégé par mot de passe (hash bcrypt généré par start.sh)
    adminAuth: process.env.NODERED_ADMIN_HASH ? {
        type: "credentials",
        users: [{
            username: process.env.NODERED_ADMIN_USER || "admin",
            password: process.env.NODERED_ADMIN_HASH,
            permissions: "*"
        }]
    } : undefined,
    logging: { console: { level: "info", metrics: false, audit: false } },
    functionGlobalContext: {}
};
