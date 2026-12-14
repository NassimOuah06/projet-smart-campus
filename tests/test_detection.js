#!/usr/bin/env node
// Test unitaire du nœud de détection Node-RED, exécuté hors Node-RED.
// Usage : node tests/test_detection.js <donnees.csv> [graine]
// Vérifie : 4 types d'alertes détectés, une seule alerte par situation,
// horodatage d'origine conservé, rejet des messages invalides.
const fs = require("fs");
const path = require("path");
const assert = require("assert");

const flows = JSON.parse(fs.readFileSync(path.join(__dirname, "..", "nodered", "data", "flows.json"), "utf8"));
const src = flows.find(n => n.type === "function").func;
const fonction = new Function("msg", "flow", "node", src);

const memoire = {};
const flow = { get: k => memoire[k], set: (k, v) => { memoire[k] = v; } };
const avertissements = [];
const node = { warn: w => avertissements.push(w) };

const csv = fs.readFileSync(process.argv[2] || "donnees.csv", "utf8").trim().split(/\r?\n/);
const entete = csv.shift().split(",");
let mesures = 0;
const alertes = [];
for (const ligne of csv) {
    const v = ligne.split(",");
    const p = {};
    entete.forEach((k, i) => {
        p[k] = ["horodatage", "luminaire", "zone"].includes(k) ? v[i] : (k === "etat" ? parseInt(v[i], 10) : parseFloat(v[i]));
    });
    const sortie = fonction({ payload: p, topic: "test" }, flow, node);
    const m = sortie[0];
    assert.strictEqual(m.payload[0].time, Date.parse(p.horodatage) * 1e6, "horodatage d'origine perdu");
    mesures++;
    for (const a of sortie[1]) alertes.push(a.payload[1].type + " " + a.payload[1].luminaire + " " + new Date(a.payload[0].time / 1e6).toISOString());
}

// Deuxième rejeu du même fichier : les 4 alertes doivent être de nouveau émises
let alertes2 = 0;
for (const ligne of csv) {
    const v = ligne.split(",");
    const p = {};
    entete.forEach((k, i) => {
        p[k] = ["horodatage", "luminaire", "zone"].includes(k) ? v[i] : (k === "etat" ? parseInt(v[i], 10) : parseFloat(v[i]));
    });
    alertes2 += fonction({ payload: p, topic: "test" }, flow, node)[1].length;
}
assert.strictEqual(alertes2, 4, "le second rejeu doit redéclencher les 4 alertes");

// Message invalide : doit être rejeté
assert.strictEqual(fonction({ payload: { luminaire: "x" }, topic: "test" }, flow, node), null);
assert.strictEqual(avertissements.length, 1);

console.log(`${mesures} mesures traitées, ${alertes.length} alertes :`);
alertes.forEach(a => console.log("  - " + a));
const types = new Set(alertes.map(a => a.split(" ")[0]));
for (const t of ["LUMINAIRE_MUET", "VALEUR_ABERRANTE", "ALLUME_HORS_PLAGE", "PANNE_PRESUMEE"]) {
    assert.ok(types.has(t), "alerte manquante : " + t);
}
assert.strictEqual(alertes.length, 4, "une seule alerte par situation attendue");
console.log("OK");
