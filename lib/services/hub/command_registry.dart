/// One entry in the 命令面板 (command palette): a destination the
/// user can jump to by typing a few characters.
class HubCommand {
  const HubCommand({
    required this.title,
    required this.keywords,
    required this.route,
    this.guestHidden = false,
  });

  final String title;

  /// Extra match terms (pinyin-free: synonyms and feature words).
  final String keywords;

  final String route;

  /// B376: personal-data destinations hidden while guest
  /// mode is on (B375 banner scope: 收藏/榜单/热力图/情绪/
  /// 隐私）. The pages guard themselves too; the palette
  /// must not offer what guest mode hides.
  final bool guestHidden;
}

/// B376: every major destination the palette knows about —
/// the four zones and shell channels, discover, personal
/// data, history/downloads, tools, every settings section
/// and the toolbox. Routes are the real registered routes
/// (module tables); argument-requiring pages (detail /
/// reader / editor / test) are deliberately absent.
const List<HubCommand> hubCommands = [
  HubCommand(
    title: '推荐',
    keywords: '首页 动漫专区 热门 home anime',
    route: '/tab/popular/',
  ),
  HubCommand(title: '精选', keywords: '编辑精选 featured', route: '/tab/featured/'),
  HubCommand(
    title: '发现',
    keywords: '内容发现 discover 探索',
    route: '/tab/discover/',
  ),
  HubCommand(title: '时光', keywords: 'moments', route: '/tab/moments/'),
  HubCommand(
    title: '时间表',
    keywords: '放送表 日程 timeline schedule',
    route: '/tab/timeline/',
  ),
  HubCommand(
    title: '追番',
    keywords: '收藏 收藏夹 collect favorites',
    route: '/tab/collect/',
    guestHidden: true,
  ),
  HubCommand(title: '我的', keywords: '个人中心 profile my', route: '/tab/my/'),
  HubCommand(title: '漫画专区', keywords: '漫画 看漫画 manga comic', route: '/manga/'),
  HubCommand(
    title: '小说专区',
    keywords: '小说 看小说 novel legado 书源',
    route: '/novel/',
  ),
  HubCommand(
    title: '影视专区',
    keywords: '影视 电视剧 电影 看电视 video movie tv',
    route: '/film/',
  ),
  HubCommand(title: '番剧搜索', keywords: '搜索 找番 search', route: '/search/'),
  HubCommand(
    title: '漫画搜索',
    keywords: '搜漫画 manga search',
    route: '/manga/search',
  ),
  HubCommand(
    title: '小说搜索',
    keywords: '搜小说 novel search',
    route: '/novel/search',
  ),
  HubCommand(title: '影视搜索', keywords: '搜影视 film search', route: '/film/search'),
  HubCommand(
    title: '排行榜',
    keywords: '热门 排名 rank TOP',
    route: '/tab/discover/rank/',
  ),
  HubCommand(
    title: '跨区热门榜',
    keywords: 'TOP 热榜 四区热门 cross ranks',
    route: '/tab/discover/cross-ranks/',
  ),
  HubCommand(
    title: '今日上新',
    keywords: '今天 新番 更新 today',
    route: '/tab/discover/today/',
  ),
  HubCommand(
    title: '每日推荐',
    keywords: '推荐 daily 今日推荐',
    route: '/tab/discover/daily/',
  ),
  HubCommand(
    title: '更新中心',
    keywords: '追番更新 放送 日历',
    route: '/tab/discover/updates/',
  ),
  HubCommand(
    title: '相似推荐',
    keywords: '相似 类似 找番 similar',
    route: '/tab/discover/similar/',
  ),
  HubCommand(
    title: '即将开播',
    keywords: '想看 倒计时 未播 预告',
    route: '/tab/discover/coming/',
  ),
  HubCommand(
    title: '随便看一部',
    keywords: '随机 纠结 选择困难 random',
    route: '/tab/discover/random/',
  ),
  HubCommand(
    title: '随机一集',
    keywords: '随机集 random episode',
    route: '/tab/discover/random-episode/',
  ),
  HubCommand(
    title: 'AI 推荐助手',
    keywords: 'AI 助手 问答 assistant',
    route: '/tab/discover/ai-assistant/',
  ),
  HubCommand(
    title: 'AI 片单',
    keywords: 'AI 歌单 播放列表 playlist',
    route: '/tab/discover/ai-playlist/',
  ),
  HubCommand(
    title: '资讯',
    keywords: '新闻 RSS news 订阅',
    route: '/tab/discover/news/',
  ),
  HubCommand(
    title: '季度新番导视',
    keywords: '导视 本季新番 season guide',
    route: '/tab/discover/season-guide',
  ),
  HubCommand(
    title: '系列合集',
    keywords: '系列 顺序 series',
    route: '/tab/discover/series',
  ),
  HubCommand(
    title: '我的榜单',
    keywords: '片单 自建 列表 list',
    route: '/tab/discover/my-lists/',
    guestHidden: true,
  ),
  HubCommand(
    title: '跨区收藏',
    keywords: '四区收藏 favorites overview',
    route: '/tab/discover/cross-favorites/',
    guestHidden: true,
  ),
  HubCommand(
    title: '继续观看',
    keywords: '续看 cross continue',
    route: '/tab/discover/cross-continue/',
    guestHidden: true,
  ),
  HubCommand(
    title: '观看统计',
    keywords: '数据 集数 时长 stats',
    route: '/tab/discover/watch-stats/',
  ),
  HubCommand(
    title: '观看报告',
    keywords: '月报 月度 报告 热力图',
    route: '/tab/discover/report/',
  ),
  HubCommand(
    title: '观看热力图',
    keywords: '热力图 日历 heatmap',
    route: '/tab/discover/watch-heatmap',
    guestHidden: true,
  ),
  HubCommand(
    title: '情绪日记',
    keywords: '情绪 心情 mood diary',
    route: '/tab/discover/mood-diary',
    guestHidden: true,
  ),
  HubCommand(
    title: '隐私空间',
    keywords: '隐私 隐藏 privacy',
    route: '/tab/discover/privacy-space',
    guestHidden: true,
  ),
  HubCommand(
    title: '数据年报',
    keywords: '年报 年度 annual report',
    route: '/tab/discover/annual-report',
  ),
  HubCommand(
    title: 'AI 观影周报',
    keywords: '周报 weekly digest',
    route: '/tab/discover/weekly-digest',
  ),
  HubCommand(
    title: '观看成就',
    keywords: '徽章 里程碑 成就 badge',
    route: '/tab/discover/achievements/',
  ),
  HubCommand(
    title: '番剧笔记',
    keywords: '备注 笔记 note',
    route: '/tab/discover/notes/',
  ),
  HubCommand(title: '观看笔记', keywords: '时间戳笔记 notes', route: '/insights/notes'),
  HubCommand(
    title: '台词搜索',
    keywords: '台词 字幕 quote',
    route: '/tab/discover/quote-search',
  ),
  HubCommand(
    title: '生日提醒',
    keywords: '生日 birthdays',
    route: '/tab/discover/birthdays',
  ),
  HubCommand(
    title: '补番计划',
    keywords: '补番 catchup',
    route: '/tab/discover/catchup-plan',
  ),
  HubCommand(
    title: '每日计划',
    keywords: '今日计划 daily plan',
    route: '/tab/discover/daily-plan',
  ),
  HubCommand(
    title: '名场面收藏夹',
    keywords: '名场面 截图 scene moments',
    route: '/tab/discover/scene-moments',
  ),
  HubCommand(
    title: '整季回顾',
    keywords: '回顾 season review',
    route: '/tab/discover/season-review',
  ),
  HubCommand(
    title: '评分预测',
    keywords: '预测 rating prediction',
    route: '/tab/discover/rating-prediction',
  ),
  HubCommand(
    title: '弃番挽回',
    keywords: '弃番 搁置 winback',
    route: '/tab/discover/abandoned-winback',
  ),
  HubCommand(title: '口味画像', keywords: '口味 偏好 taste', route: '/insights/taste'),
  HubCommand(title: '收藏过期提醒', keywords: '过期 久未看 stale', route: '/insights/stale-collect', guestHidden: true),
  HubCommand(title: '追番订阅导出', keywords: '日历订阅 ics calendar export', route: '/insights/calendar-export', guestHidden: true),
  HubCommand(title: '评分分布与个人偏差', keywords: '评分偏差 分布 rating bias', route: '/insights/rating-bias', guestHidden: true),
  HubCommand(
    title: '观影日历',
    keywords: '日历 calendar',
    route: '/insights/calendar',
  ),
  HubCommand(
    title: '放送倒计时',
    keywords: '倒计时 countdown',
    route: '/insights/countdown',
  ),
  HubCommand(title: '流量用量', keywords: '流量 traffic', route: '/insights/traffic'),
  HubCommand(title: '网页遥控器', keywords: '遥控 remote', route: '/insights/remote'),
  HubCommand(
    title: '收藏健康度',
    keywords: '健康检查 library health',
    route: '/tab/collect/health',
  ),
  HubCommand(
    title: '历史记录',
    keywords: '历史 观看记录 history',
    route: '/settings/history/',
  ),
  HubCommand(
    title: '离线下载',
    keywords: '下载 download',
    route: '/settings/download/',
  ),
  HubCommand(
    title: '本地视频',
    keywords: '本地文件 local video',
    route: '/local-video/',
  ),
  HubCommand(
    title: '漫画历史',
    keywords: '阅读历史 manga history',
    route: '/manga/history',
  ),
  HubCommand(title: '漫画源管理', keywords: '漫画源 sources', route: '/manga/sources'),
  HubCommand(
    title: '漫画设置',
    keywords: 'manga settings',
    route: '/manga/settings',
  ),
  HubCommand(
    title: '漫画诊断',
    keywords: '诊断 diagnostics',
    route: '/manga/diagnostics',
  ),
  HubCommand(
    title: '小说下载',
    keywords: '小说离线 novel downloads',
    route: '/novel/downloads',
  ),
  HubCommand(
    title: '小说本地书籍',
    keywords: '本地书 local books',
    route: '/novel/local',
  ),
  HubCommand(
    title: '小说诊断',
    keywords: '书源诊断 diagnostics',
    route: '/novel/diagnostics',
  ),
  HubCommand(
    title: '影视历史',
    keywords: '影视观看记录 film history',
    route: '/film/history',
  ),
  HubCommand(
    title: '影视下载',
    keywords: '影视离线 film downloads',
    route: '/film/downloads',
  ),
  HubCommand(
    title: '追剧日历',
    keywords: '影视日历 film calendar',
    route: '/film/calendar',
  ),
  HubCommand(title: '云端片单', keywords: '云片单 cloud lists', route: '/film/cloud'),
  HubCommand(
    title: '车载大按钮模式',
    keywords: '车载 驾驶 car mode',
    route: '/tab/discover/car-mode',
    // B387 (#6): car mode is guest-hidden.
    guestHidden: true,
  ),
  HubCommand(
    title: '迁移助手',
    keywords: '迁移 导入名单 migration import',
    route: '/tab/discover/migration',
  ),
  HubCommand(
    title: '视频壁纸',
    keywords: '壁纸 wallpaper',
    route: '/tab/discover/video-wallpaper',
  ),
  HubCommand(
    title: '通知中心',
    keywords: '通知 notifications',
    route: '/settings/notifications',
  ),
  HubCommand(title: '好友动态', keywords: '好友 friends', route: '/social/friends'),
  HubCommand(title: '关注人物', keywords: '声优 follows', route: '/social/follows'),
  HubCommand(
    title: '双人同看',
    keywords: '同看 watch room',
    route: '/social/watch-room',
  ),
  HubCommand(
    title: '档案切换',
    keywords: '多档案 profiles',
    route: '/profile/profiles',
    // B387 (#1): profile switching is guest-hidden.
    guestHidden: true,
  ),
  HubCommand(title: '全部设置', keywords: '设置 settings', route: '/settings/'),
  HubCommand(title: '外观设置', keywords: '主题 theme 外观', route: '/settings/theme'),
  HubCommand(
    title: '显示模式',
    keywords: '显示 display mode',
    route: '/settings/theme/display',
  ),
  HubCommand(
    title: '播放设置',
    keywords: '播放 倍速 缓冲 跳过 设置',
    route: '/settings/player/',
  ),
  HubCommand(
    title: '解码设置',
    keywords: '解码 decoder',
    route: '/settings/player/decoder',
  ),
  HubCommand(
    title: '渲染设置',
    keywords: '渲染 renderer',
    route: '/settings/player/renderer',
  ),
  HubCommand(
    title: '超分辨率',
    keywords: '超分 super resolution',
    route: '/settings/player/super',
  ),
  HubCommand(
    title: '弹幕设置',
    keywords: '弹幕 danmaku',
    route: '/settings/danmaku/',
  ),
  HubCommand(
    title: '弹幕屏蔽',
    keywords: '弹幕 屏蔽 关键词',
    route: '/settings/danmaku/shield',
  ),
  HubCommand(
    title: '规则管理',
    keywords: '规则 源 插件 plugin',
    route: '/settings/plugin/',
  ),
  HubCommand(
    title: '规则仓库',
    keywords: '规则源 repository',
    route: '/settings/plugin/repository',
  ),
  HubCommand(
    title: '规则健康',
    keywords: '源健康 rule health',
    route: '/settings/plugin/health',
  ),
  HubCommand(
    title: '下载设置',
    keywords: '下载 download 设置',
    route: '/settings/download-settings',
  ),
  HubCommand(title: '同步备份', keywords: '同步 sync 备份', route: '/settings/sync'),
  HubCommand(
    title: 'WebDAV 同步',
    keywords: 'webdav 同步',
    route: '/settings/webdav/',
  ),
  HubCommand(
    title: 'Bangumi 同步',
    keywords: 'bangumi 同步',
    route: '/settings/bangumi/',
  ),
  HubCommand(
    title: 'AniList 同步',
    keywords: 'anilist 同步',
    route: '/settings/anilist/',
  ),
  HubCommand(
    title: '存储管理',
    keywords: '存储 空间 storage',
    route: '/settings/storage',
  ),
  HubCommand(title: '日志', keywords: '日志 logs', route: '/settings/storage/logs'),
  HubCommand(title: '代理设置', keywords: '代理 proxy', route: '/settings/proxy/'),
  HubCommand(
    title: '界面设置',
    keywords: '界面 interface',
    route: '/settings/interface',
  ),
  HubCommand(
    title: '键盘设置',
    keywords: '快捷键 keyboard hotkeys',
    route: '/settings/keyboard',
  ),
  HubCommand(
    title: '检查更新',
    keywords: '更新 update 版本',
    route: '/settings/update',
  ),
  HubCommand(title: '更多设置', keywords: '扩展 extras', route: '/settings/extras'),
  HubCommand(
    title: '动漫功能仓库',
    keywords: '功能仓库 feature repo',
    route: '/settings/anime-features',
  ),
  HubCommand(
    title: '影视功能仓库',
    keywords: '影视功能 film features',
    route: '/film/features',
  ),
  HubCommand(
    title: '小说功能仓库',
    keywords: '小说功能 novel features',
    route: '/novel/features',
  ),
  HubCommand(
    title: '关于 Anikumo',
    keywords: '关于 about 版本',
    route: '/settings/about/',
  ),
  HubCommand(title: '使用帮助', keywords: '帮助 help', route: '/settings/about/help'),
  HubCommand(title: '工具箱', keywords: '工具 toolbox', route: '/settings/toolbox'),
  HubCommand(
    title: '本地备份与恢复',
    keywords: '备份 导出 导入 backup',
    route: '/settings/toolbox/backup/',
  ),
  HubCommand(
    title: '源站测速排行',
    keywords: '测速 源速度 speed',
    route: '/settings/toolbox/source-speed',
  ),
  HubCommand(
    title: '源站健康报告',
    keywords: '源健康 source health',
    route: '/settings/toolbox/source-health',
  ),
  HubCommand(
    title: '封面修复',
    keywords: '封面 cover repair',
    route: '/settings/toolbox/cover-repair',
  ),
  HubCommand(
    title: '局域网媒体',
    keywords: 'DLNA NAS 媒体 dlna',
    route: '/settings/toolbox/dlna-media',
  ),
  HubCommand(
    title: '离线资料库',
    keywords: '离线库 offline library',
    route: '/settings/toolbox/offline-library',
  ),
  HubCommand(
    title: '规则版本存档',
    keywords: '规则存档 rule archive',
    route: '/settings/toolbox/rule-archive',
  ),
  HubCommand(
    title: '源站登录状态',
    keywords: '登录 cookie plugin cookies',
    route: '/settings/toolbox/plugin-cookies',
  ),
  HubCommand(
    title: '截图相册',
    keywords: '截图 screenshot album',
    route: '/settings/toolbox/screenshot-album',
  ),
  HubCommand(
    title: '玻璃效果',
    keywords: '毛玻璃 glass 模糊',
    route: '/settings/toolbox/glass/',
  ),
  HubCommand(
    title: '卡片样式',
    keywords: '卡片 封面 样式 UI card',
    route: '/settings/toolbox/card-style/',
  ),
];

/// Pure matcher for the palette: case-insensitive substring matching
/// over title and keywords. Title hits rank above keyword hits, and a
/// title prefix hit ranks highest. An empty query returns everything
/// in registry order. [guestMode] drops guest-hidden entries.
List<HubCommand> matchCommands(
  String query, [
  List<HubCommand> all = hubCommands,
  bool guestMode = false,
]) {
  final visible = guestMode ? all.where((c) => !c.guestHidden).toList() : all;
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return visible;
  final scored = <({HubCommand command, int score, int index})>[];
  for (var i = 0; i < visible.length; i++) {
    final command = visible[i];
    final title = command.title.toLowerCase();
    var score = 0;
    if (title.startsWith(q)) {
      score = 100;
    } else if (title.contains(q)) {
      score = 80;
    } else if (command.keywords.toLowerCase().contains(q)) {
      score = 50;
    }
    if (score > 0) {
      scored.add((command: command, score: score, index: i));
    }
  }
  // B388: Dart's sort is not stable — equal scores (e.g.
  // 同步备份 and 本地备份与恢复 both title-hit 备份) must
  // keep registry order instead of shuffling per run.
  scored.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    return byScore != 0 ? byScore : a.index.compareTo(b.index);
  });
  return scored.map((entry) => entry.command).toList();
}
