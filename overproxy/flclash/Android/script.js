// 私人副本中替换各节点的 server、port、password 和 sni 后再在 FlClash 中使用
function main(config) {
  const customProxies = [
    {
      name: "hk.hkt",
      type: "anytls",
      server: "REPLACE_HK_HKT_SERVER",
      port: 0, // 替换为实际端口
      password: "REPLACE_HK_HKT_PASSWORD",
      sni: "REPLACE_HK_HKT_SNI",
      alpn: ["h2", "http/1.1"],
      "client-fingerprint": "chrome",
      "skip-cert-verify": false,
      udp: true
    },
    {
      name: "hk.dmit",
      type: "anytls",
      server: "REPLACE_HK_DMIT_SERVER",
      port: 0, // 替换为实际端口
      password: "REPLACE_HK_DMIT_PASSWORD",
      sni: "REPLACE_HK_DMIT_SNI",
      alpn: ["h2", "http/1.1"],
      "client-fingerprint": "chrome",
      "skip-cert-verify": false,
      udp: true
    },
    {
      name: "us.dmit",
      type: "anytls",
      server: "REPLACE_US_DMIT_SERVER",
      port: 0, // 替换为实际端口
      password: "REPLACE_US_DMIT_PASSWORD",
      sni: "REPLACE_US_DMIT_SNI",
      alpn: ["h2", "http/1.1"],
      "client-fingerprint": "chrome",
      "skip-cert-verify": false,
      udp: true
    }
  ];

  const groupAdditions = [
    { name: "HK", proxies: ["hk.hkt", "hk.dmit"] },
    { name: "US", proxies: ["us.dmit"] }
  ];

  const nodeDnsServers = [
    "https://223.5.5.5/dns-query",
    "https://1.12.12.12/dns-query"
  ];

  config.proxies = config.proxies || [];
  config["proxy-groups"] = config["proxy-groups"] || [];
  config.dns = config.dns || {};

  if (
    !Array.isArray(config.dns["proxy-server-nameserver"]) ||
    config.dns["proxy-server-nameserver"].length === 0
  ) {
    config.dns["proxy-server-nameserver"] = [...nodeDnsServers];
  }

  config.dns["proxy-server-nameserver-policy"] = {
    ...(config.dns["proxy-server-nameserver-policy"] || {}),
    ...Object.fromEntries(
      customProxies.map(proxy => [proxy.server, [...nodeDnsServers]])
    )
  };

  for (const proxy of customProxies) {
    const proxyIndex = config.proxies.findIndex(
      item => item.name === proxy.name
    );

    if (proxyIndex >= 0) {
      config.proxies[proxyIndex] = proxy;
    } else {
      config.proxies.push(proxy);
    }
  }

  for (const { name: groupName, proxies: proxyNames } of groupAdditions) {
    const group = config["proxy-groups"].find(
      item => item.name === groupName
    );

    if (!group) {
      throw new Error(`配置中找不到名为 "${groupName}" 的策略组`);
    }

    group.proxies = group.proxies || [];

    for (const proxyName of proxyNames) {
      if (!group.proxies.includes(proxyName)) {
        group.proxies.push(proxyName);
      }
    }
  }

  return config;
}
