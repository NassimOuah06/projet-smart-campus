FROM nodered/node-red:4.0.5

# Installé hors de /data, qui est remplacé par le volume monté
WORKDIR /usr/src/node-red
RUN npm install --no-update-notifier --no-fund --omit=dev node-red-contrib-influxdb@0.7.0
