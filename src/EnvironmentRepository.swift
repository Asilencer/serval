import Foundation

struct EnvironmentRepository: Sendable {
    enum EnvironmentError: LocalizedError {
        case remoteHostRequired
        case unsupportedOperatingSystem(String)
        case invalidSnapshot

        var errorDescription: String? {
            switch self {
            case .remoteHostRequired:
                return "环境信息仅对远程 Linux 主机开放"
            case .unsupportedOperatingSystem(let value):
                return "远程主机不是受支持的 Linux 系统：\(value)"
            case .invalidSnapshot:
                return "无法解析远程环境信息"
            }
        }
    }

    func load(for host: ManagedHost) throws -> ServerEnvironment {
        guard host.isRemote, let alias = host.sshAlias else {
            throw EnvironmentError.remoteHostRequired
        }
        return try loadLinux(
            host: host,
            transport: SSHTransport(alias: alias)
        )
    }

    private func loadLinux(
        host: ManagedHost,
        transport: SSHTransport
    ) throws -> ServerEnvironment {
        let output = try transport.runBash(Self.linuxProbeScript, timeout: 35)
        let records = decodeRecords(output)
        guard let os = records["os"]?.first else {
            throw EnvironmentError.invalidSnapshot
        }
        guard os.lowercased() == "linux" else {
            throw EnvironmentError.unsupportedOperatingSystem(os)
        }

        return ServerEnvironment(
            hostID: host.id,
            hostName: records["hostname"]?.first ?? host.hostName,
            userName: records["user"]?.first ?? host.user ?? "",
            homeDirectory: records["home"]?.first ?? "",
            loginShell: records["shell"]?.first ?? "",
            pathEntries: records["path"] ?? [],
            operatingSystem: records["pretty_os"]?.first ?? "Linux",
            kernel: records["kernel"]?.first ?? "",
            architecture: records["architecture"]?.first ?? "",
            uptime: records["uptime"]?.first ?? "",
            timeZone: records["timezone"]?.first ?? "",
            cpuModel: records["cpu_model"]?.first ?? "",
            logicalCPUCount: Int(records["cpu_count"]?.first ?? "") ?? 0,
            loadAverage: records["load"]?.first ?? "",
            totalMemoryBytes: Int64(records["memory_total"]?.first ?? "") ?? 0,
            availableMemoryBytes: Int64(records["memory_available"]?.first ?? "") ?? 0,
            defaultGateway: records["gateway"]?.first,
            dnsServers: records["dns"] ?? [],
            networkInterfaces: (records["network"] ?? []).compactMap(parseNetwork),
            disks: (records["disk"] ?? []).compactMap(parseDisk),
            installedTools: (records["tool"] ?? [])
                .compactMap(parseTool)
                .sorted {
                    if $0.category != $1.category {
                        return $0.category < $1.category
                    }
                    return $0.name.localizedCaseInsensitiveCompare($1.name)
                        == .orderedAscending
                },
            homeConfigurations: (records["home_config"] ?? [])
                .compactMap(parseHomeConfiguration)
                .sorted {
                    if $0.scope != $1.scope {
                        return $0.scope < $1.scope
                    }
                    return $0.name.localizedCaseInsensitiveCompare($1.name)
                        == .orderedAscending
                },
            collectedAt: Date()
        )
    }

    private func decodeRecords(_ output: String) -> [String: [String]] {
        output.components(separatedBy: .newlines).reduce(into: [:]) { result, line in
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard parts.count == 2,
                  let data = Data(base64Encoded: parts[1]),
                  let value = String(data: data, encoding: .utf8) else {
                return
            }
            result[parts[0], default: []].append(value)
        }
    }

    private func parseNetwork(_ value: String) -> NetworkEnvironmentInfo? {
        let fields = value.split(separator: "|", maxSplits: 1).map(String.init)
        guard fields.count == 2 else { return nil }
        return NetworkEnvironmentInfo(interface: fields[0], address: fields[1])
    }

    private func parseDisk(_ value: String) -> DiskEnvironmentInfo? {
        let fields = value
            .split(separator: "|", omittingEmptySubsequences: false)
            .map(String.init)
        guard fields.count == 5,
              let total = Int64(fields[2]),
              let used = Int64(fields[3]),
              let available = Int64(fields[4]) else {
            return nil
        }
        return DiskEnvironmentInfo(
            filesystem: fields[0],
            mountPoint: fields[1],
            totalBytes: total,
            usedBytes: used,
            availableBytes: available
        )
    }

    private func parseTool(_ value: String) -> InstalledToolInfo? {
        let fields = value
            .split(
                separator: "|",
                maxSplits: 3,
                omittingEmptySubsequences: false
            )
            .map(String.init)
        guard fields.count == 4, !fields[2].isEmpty else { return nil }
        return InstalledToolInfo(
            category: fields[0],
            name: fields[1],
            executablePath: fields[2],
            version: fields[3].isEmpty ? nil : fields[3]
        )
    }

    private func parseHomeConfiguration(_ value: String) -> HomeConfigurationInfo? {
        let fields = value
            .split(
                separator: "|",
                maxSplits: 7,
                omittingEmptySubsequences: false
            )
            .map(String.init)
        guard fields.count == 8,
              let size = Int64(fields[4]),
              let modifiedAt = TimeInterval(fields[7]) else {
            return nil
        }
        return HomeConfigurationInfo(
            name: fields[0],
            scope: fields[1],
            path: fields[2],
            kind: fields[3],
            size: size,
            permissions: fields[5],
            owner: fields[6],
            modifiedAt: Date(timeIntervalSince1970: modifiedAt)
        )
    }

    private static let linuxProbeScript = """
    set -uo pipefail
    \(SSHTransport.effectivePathBootstrap)

    emit() {
      local key="$1"
      local value="${2-}"
      printf '%s\\t%s\\n' "$key" "$(printf '%s' "$value" | base64 -w0)"
    }

    version_command() {
      if command -v timeout >/dev/null 2>&1; then
        timeout 2s "$@" </dev/null
      else
        "$@" </dev/null
      fi
    }

    tool_version() {
      local name="$1"
      local path="$2"
      case "$name" in
        ssh) version_command "$path" -V 2>&1 | head -n1 ;;
        java) version_command "$path" -version 2>&1 | head -n1 ;;
        nginx) version_command "$path" -v 2>&1 | head -n1 ;;
        openssl) version_command "$path" version 2>&1 | head -n1 ;;
        *) version_command "$path" --version 2>&1 | head -n1 ;;
      esac
    }

    emit os "$(uname -s)"
    emit hostname "$(hostname)"
    emit user "$(id -un)"
    emit home "$HOME"
    emit shell "${SHELL:-$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f7)}"
    printf '%s' "$PATH" | tr ':' '\\n' | while read -r entry; do
      [[ -n "$entry" ]] && emit path "$entry"
    done

    emit pretty_os "$(sed -n 's/^PRETTY_NAME=//p' /etc/os-release 2>/dev/null | tr -d '"')"
    emit kernel "$(uname -r)"
    emit architecture "$(uname -m)"
    emit uptime "$(uptime -p 2>/dev/null || uptime)"
    emit timezone "$(timedatectl show -p Timezone --value 2>/dev/null || date +%Z)"
    emit cpu_model "$(lscpu 2>/dev/null | sed -n 's/^Model name:[[:space:]]*//p' | head -n1)"
    emit cpu_count "$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc)"
    emit load "$(cut -d' ' -f1-3 /proc/loadavg 2>/dev/null)"
    emit memory_total "$(
      awk '/MemTotal:/ {printf "%.0f", $2 * 1024}' /proc/meminfo 2>/dev/null
    )"
    emit memory_available "$(
      awk '/MemAvailable:/ {printf "%.0f", $2 * 1024}' /proc/meminfo 2>/dev/null
    )"
    emit gateway "$(ip route show default 2>/dev/null | awk 'NR==1 {print $3}')"

    awk '/^nameserver / {print $2}' /etc/resolv.conf 2>/dev/null | while read -r dns; do
      emit dns "$dns"
    done

    ip -o addr show scope global 2>/dev/null |
      awk '{print $2 "|" $4}' |
      while IFS='|' read -r interface address; do
        emit network "${interface}|${address}"
      done

    df -B1 -P -x tmpfs -x devtmpfs 2>/dev/null |
      tail -n +2 |
      while read -r fs total used free _ mount; do
        emit disk "${fs}|${mount}|${total}|${used}|${free}"
      done

    declare -A known_tools=()
    while IFS='|' read -r category tool; do
      path="$(command -v "$tool" 2>/dev/null || true)"
      [[ -n "$path" ]] || continue
      known_tools["$tool"]=1
      version="$(tool_version "$tool" "$path" || true)"
      emit tool "${category}|${tool}|${path}|${version}"
    done <<'TOOLS'
    Agent|codex
    Agent|claude
    Agent|traecli
    Agent|trae-cli
    Agent|trae-agent
    Agent|traex
    Agent|opencode
    Agent|aider
    Agent|goose
    Agent|gemini
    Shell|bash
    Shell|zsh
    Shell|fish
    Shell|dash
    Shell|tmux
    Shell|screen
    Shell|starship
    Shell|direnv
    Shell|zoxide
    Shell|fzf
    版本控制|git
    版本控制|gh
    版本控制|glab
    版本控制|svn
    版本控制|hg
    版本控制|jj
    运行时|go
    运行时|rustc
    运行时|cargo
    运行时|node
    运行时|npm
    运行时|npx
    运行时|pnpm
    运行时|yarn
    运行时|bun
    运行时|deno
    运行时|python
    运行时|python3
    运行时|pip
    运行时|pip3
    运行时|pipx
    运行时|uv
    运行时|uvx
    运行时|ruby
    运行时|gem
    运行时|java
    运行时|javac
    运行时|kotlin
    运行时|lua
    运行时|php
    运行时|perl
    运行时|dotnet
    构建工具|make
    构建工具|cmake
    构建工具|ninja
    构建工具|meson
    构建工具|gcc
    构建工具|g++
    构建工具|clang
    构建工具|clang++
    构建工具|gradle
    构建工具|mvn
    构建工具|bazel
    构建工具|buck2
    构建工具|just
    构建工具|task
    容器与基础设施|docker
    容器与基础设施|docker-compose
    容器与基础设施|podman
    容器与基础设施|nerdctl
    容器与基础设施|kubectl
    容器与基础设施|helm
    容器与基础设施|k9s
    容器与基础设施|kind
    容器与基础设施|minikube
    容器与基础设施|terraform
    容器与基础设施|tofu
    容器与基础设施|ansible
    容器与基础设施|vagrant
    包管理|apt
    包管理|apt-get
    包管理|dpkg
    包管理|dnf
    包管理|yum
    包管理|rpm
    包管理|pacman
    包管理|snap
    包管理|flatpak
    包管理|brew
    包管理|nix
    数据工具|jq
    数据工具|yq
    数据工具|sqlite3
    数据工具|psql
    数据工具|mysql
    数据工具|redis-cli
    数据工具|mongosh
    数据工具|duckdb
    数据工具|clickhouse-client
    网络工具|curl
    网络工具|wget
    网络工具|http
    网络工具|rsync
    网络工具|ssh
    网络工具|scp
    网络工具|sftp
    网络工具|nmap
    网络工具|openssl
    网络工具|dig
    网络工具|nslookup
    网络工具|nc
    网络工具|socat
    网络工具|grpcurl
    网络工具|websocat
    云平台|aws
    云平台|gcloud
    云平台|az
    云平台|doctl
    云平台|flyctl
    云平台|vercel
    云平台|netlify
    编辑器|vim
    编辑器|nvim
    编辑器|code
    编辑器|zed
    编辑器|nano
    编辑器|emacs
    服务工具|nginx
    服务工具|systemctl
    服务工具|supervisorctl
    服务工具|pm2
    服务工具|journalctl
    开发工具|rg
    开发工具|fd
    开发工具|bat
    开发工具|eza
    开发工具|tree
    开发工具|shellcheck
    开发工具|shfmt
    开发工具|mise
    开发工具|asdf
    开发工具|mc
    诊断工具|btop
    诊断工具|htop
    诊断工具|lsof
    诊断工具|strace
    诊断工具|tcpdump
    诊断工具|k6
    诊断工具|vegeta
    诊断工具|hey
    诊断工具|wrk
    TOOLS

    while IFS= read -r path_dir; do
      case "$path_dir" in
        /bin|/sbin|/usr/bin|/usr/sbin) continue ;;
      esac
      [[ -d "$path_dir" ]] || continue

      while IFS= read -r -d '' path; do
        tool="$(basename -- "$path")"
        case "$tool" in
          *.bak|*.old|*.disabled|*.tmp|*~) continue ;;
        esac
        [[ -n "${known_tools[$tool]+x}" ]] && continue
        known_tools["$tool"]=1
        emit tool "其他 CLI|${tool}|${path}|"
      done < <(
        find -L "$path_dir" -mindepth 1 -maxdepth 1 \
          -type f -perm /111 -print0 2>/dev/null | sort -z
      )
    done < <(printf '%s' "$PATH" | tr ':' '\\n')

    emit_home_config() {
      local path="$1"
      local scope="$2"
      local name kind metadata
      name="$(basename -- "$path")"
      if [[ -L "$path" ]]; then
        kind="符号链接"
      elif [[ -d "$path" ]]; then
        kind="目录"
      else
        kind="文件"
      fi
      metadata="$(stat -c '%s|%a|%U|%Y' -- "$path" 2>/dev/null || printf '0|||0')"
      emit home_config "${name}|${scope}|${path}|${kind}|${metadata}"
    }

    find -H "$HOME" -mindepth 1 -maxdepth 1 -name '.*' -print0 2>/dev/null |
      sort -z |
      head -z -n 240 |
      while IFS= read -r -d '' path; do
        emit_home_config "$path" "HOME"
      done

    if [[ -d "$HOME/.config" ]]; then
      find "$HOME/.config" -mindepth 1 -maxdepth 1 -print0 2>/dev/null |
        sort -z |
        head -z -n 240 |
        while IFS= read -r -d '' path; do
          emit_home_config "$path" "~/.config"
        done
    fi
    """
}
