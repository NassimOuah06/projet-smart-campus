FROM nodered/node-red:4.0.5

# Les modules sont installés dans le répertoire de Node-RED et non dans /data :
# /data est monté depuis ./nodered/data (bind mount), ce qui masquerait des
# modules installés à cet endroit pendant la construction de l'image.
WORKDIR /usr/src/node-red
RUN npm install --no-update-notifier --no-fund --omit=dev node-red-contrib-influxdb@0.7.0
