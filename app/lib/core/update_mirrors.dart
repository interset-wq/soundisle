/// GitHub 加速线路。
///
/// 国内直连 `github.com` / `api.github.com` 经常超时，而 Release 资产动辄几十
/// MB，一次失败就白等。这里内置一小份前缀式镜像：把原地址拼在镜像后面即可
/// 得到可访问的地址，装不上的时候按顺序换下一条。
///
/// 排序铁律沿用 myMusic：镜像优先、直连最后兜底。能代理 `api.github.com` 的
/// 线路才适合查版本，只转发 `objects.githubusercontent.com` 的线路只能下载。
class UpdateMirror {
  const UpdateMirror({
    required this.id,
    required this.prefix,
    required this.proxiesApi,
  });

  /// 稳定的内部标识，日志和排错用。
  final String id;

  /// 拼在原始地址前面的前缀，空串表示直连。
  final String prefix;

  /// 是否能转发 `api.github.com`（查版本要它）。
  final bool proxiesApi;

  /// 为 [target] 拼出这条线路的地址；直连原样返回。
  String urlFor(String target) {
    if (prefix.isEmpty) return target;
    return '${prefix.replaceFirst(RegExp(r'/+$'), '')}/$target';
  }
}

/// 内置线路，顺序即尝试顺序。
const List<UpdateMirror> builtInUpdateMirrors = [
  UpdateMirror(id: 'gh-proxy.org', prefix: 'https://gh-proxy.org/', proxiesApi: true),
  UpdateMirror(id: 'gh-proxy.com', prefix: 'https://gh-proxy.com/', proxiesApi: true),
  UpdateMirror(id: 'ghfast.top', prefix: 'https://ghfast.top/', proxiesApi: false),
  UpdateMirror(id: 'gh.3w.pm', prefix: 'https://gh.3w.pm/', proxiesApi: false),
  UpdateMirror(id: 'cors.isteed.cc', prefix: 'https://cors.isteed.cc/', proxiesApi: false),
  UpdateMirror(id: 'ghproxy.net', prefix: 'https://ghproxy.net/', proxiesApi: false),
  UpdateMirror(id: 'direct', prefix: '', proxiesApi: true),
];

/// [url] 依次经过所有可用线路得到的候选地址。
///
/// [forApi] 为真时只保留能代理 API 的线路，避免把 404 当成「没有新版本」。
List<String> updateUrlCandidates(String url, {bool forApi = false}) {
  return [
    for (final mirror in builtInUpdateMirrors)
      if (!forApi || mirror.proxiesApi) mirror.urlFor(url),
  ];
}