require "yaml"

path, overlay_path = ARGV
abort "Usage: ruby apply.rb TARGET.yaml linkcube.yaml" unless path && overlay_path
overlay = YAML.safe_load_file(overlay_path)
nodes = overlay.fetch("proxies")
abort "请先填写 linkcube.yaml 中的节点凭据" if nodes.to_s.include?("REPLACE_")

config = YAML.safe_load_file(path, aliases: true)
groups = config.fetch("proxy-groups").to_h { |group| [group.fetch("name"), group] }
groups.fetch("JP") # 第一条规则的目标策略组
overlay.fetch("group-members").each do |name, additions|
  group = groups.fetch(name)
  group["proxies"] = group.fetch("proxies") | additions
end

fallback_path = File.join(File.dirname(overlay_path), "fallback.yaml")
if File.file?(fallback_path)
  fallback = YAML.safe_load_file(fallback_path)
  excluded = fallback.fetch("exclude_groups").map(&:downcase)
  groups.each_value do |group|
    next unless group["type"] == "select"
    next if excluded.include?(group.fetch("name").downcase)

    group["proxies"] = Array(group["proxies"]) | fallback.fetch("fallback_nodes")
  end
end

proxies = config.fetch("proxies")
nodes.each do |node|
  index = proxies.index { |entry| entry["name"] == node.fetch("name") }
  if index
    proxies[index] = node
  else
    proxies << node
  end
end

dns = config["dns"] ||= {}
policy = dns["proxy-server-nameserver-policy"] ||= {}
policy.merge!(overlay.fetch("dns").fetch("proxy-server-nameserver-policy"))
priority = overlay.fetch("priority-rules")
config["rules"] = priority + (config.fetch("rules") - priority)

temporary = "#{path}.linkcube-#{Process.pid}"
begin
  File.open(temporary, "wx", 0600) { |file| YAML.dump(config, file) }
  File.rename(temporary, path)
ensure
  File.unlink(temporary) if File.exist?(temporary)
end
