import mqtt from "mqtt";

const [mode, portText, topic, payload = "", qosText = "1"] = process.argv.slice(2);
const port = Number(portText);
const qos = Number(qosText);
if (!(["pub", "sub"].includes(mode)) || !Number.isInteger(port) || !topic || ![0, 1, 2].includes(qos)) {
  console.error("usage: node mqttjs_peer.mjs pub|sub PORT TOPIC [PAYLOAD] [QOS]");
  process.exit(2);
}

const host = process.env.MOON_MQTT_BROKER_HOST || "127.0.0.1";
// 默认走原生 TCP；WS 互操作脚本把 MOON_MQTT_URL_SCHEME 设为 "ws"，
// 主 harness 不设该变量，行为保持 mqtt:// 不变。
const scheme = process.env.MOON_MQTT_URL_SCHEME || "mqtt";
const client = mqtt.connect(`${scheme}://${host}:${port}`, {
  protocolVersion: 4,
  clean: true,
  reconnectPeriod: 0,
  connectTimeout: 5000,
});

const fail = (error) => {
  console.error(error instanceof Error ? error.stack : String(error));
  client.end(true, () => process.exit(1));
};

client.on("error", fail);
client.on("connect", () => {
  if (mode === "pub") {
    client.publish(topic, payload, { qos }, (error) => {
      if (error) return fail(error);
      console.log("PUBLISHED");
      client.end(false);
    });
    return;
  }
  client.subscribe(topic, { qos }, (error) => {
    if (error) return fail(error);
    console.log("READY");
  });
});

client.on("message", (receivedTopic, bytes) => {
  console.log(`MESSAGE ${receivedTopic} ${bytes.toString("utf8")}`);
  client.end(false);
});
