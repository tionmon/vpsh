function main(config) {
  const proxyName = "us.lodi";
  const groupNames = ["OpenAI", "Google"];
  const customRules = [
    "DOMAIN-KEYWORD,dmm,JP",
    "GEOSITE,category-ai-!cn,OpenAI",
    "GEOSITE,private,DIRECT",
    "GEOIP,LAN,DIRECT,no-resolve"
  ];

  config.proxies = config.proxies || [];
  config["proxy-groups"] = config["proxy-groups"] || [];
  config.rules = config.rules || [];

  const proxy = {
    name: proxyName,
    type: "socks5",
    server: "170.106.105.175",
    port: 19014,
    username: "xxx",
    password: "xxx",
    "dialer-proxy": "US"
  };

  const proxyIndex = config.proxies.findIndex(
    item => item.name === proxyName
  );

  if (proxyIndex >= 0) {
    config.proxies[proxyIndex] = proxy;
  } else {
    config.proxies.push(proxy);
  }

  for (const groupName of groupNames) {
    const group = config["proxy-groups"].find(
      item => item.name === groupName
    );

    if (!group) {
      throw new Error(`配置中找不到名为 "${groupName}" 的策略组`);
    }

    group.proxies = group.proxies || [];

    if (!group.proxies.includes(proxyName)) {
      group.proxies.push(proxyName);
    }
  }

  config.rules = [
    ...customRules,
    ...config.rules.filter(rule => !customRules.includes(rule))
  ];

  return config;
}
