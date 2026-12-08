FROM nodered/node-red:4.0.5

COPY package.json /data/package.json
WORKDIR /data
RUN npm install --unsafe-perm --no-update-notifier --no-fund --only=production
WORKDIR /usr/src/node-red