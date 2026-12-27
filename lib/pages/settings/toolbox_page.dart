import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/widget/editorial_kit.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/pages/discover/command_palette.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

/// 工具箱 (batch 37: its own shell tab, split out of the
/// discover page). Batch 55: at the user's request it now
/// lives inside Settings — same seven rows in the same
/// numbered editorial index style, presented as a settings
/// detail page; its three own sub-pages (card style, glass,
/// backup) moved along to /settings/toolbox/*.
class ToolboxPage extends StatelessWidget {
  const ToolboxPage({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsDetailScaffold(
      title: Text(S.t('工具箱')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          EditorialIndexRow(
            index: '01',
            icon: AnikumoIcons.terminal_rounded,
            title: S.t('命令面板'),
            subtitle: S.t('输入关键词，直达任意功能'),
            onTap: () => showCommandPalette(context),
          ),
          const EditorialHairline(),
          EditorialIndexRow(
            index: '02',
            icon: AnikumoIcons.style_outlined,
            title: S.t('卡片样式'),
            subtitle: S.t('五种番剧卡片外观，全局生效'),
            onTap: () => context.pushNamed('/settings/toolbox/card-style'),
          ),
          const EditorialHairline(),
          EditorialIndexRow(
            index: '03',
            icon: AnikumoIcons.blur_on_rounded,
            title: S.t('玻璃效果'),
            subtitle: S.t('刊头与面板的半透明强度'),
            onTap: () => context.pushNamed('/settings/toolbox/glass'),
          ),
          const EditorialHairline(),
          EditorialIndexRow(
            index: '04',
            icon: AnikumoIcons.backup_outlined,
            title: S.t('本地备份与恢复'),
            subtitle: S.t('历史、收藏、榜单导出为一个文件'),
            onTap: () => context.pushNamed('/settings/toolbox/backup'),
          ),
          const EditorialHairline(),
          EditorialIndexRow(
            index: '05',
            icon: AnikumoIcons.block_rounded,
            title: S.t('弹幕屏蔽'),
            subtitle: S.t('关键词与规则屏蔽'),
            onTap: () => context.pushNamed('/settings/danmaku/shield'),
          ),
          const EditorialHairline(),
          EditorialIndexRow(
            index: '06',
            icon: AnikumoIcons.extension_outlined,
            title: S.t('规则管理'),
            subtitle: S.t('视频源规则的导入与编辑'),
            onTap: () => context.pushNamed('/settings/plugin/'),
          ),
          const EditorialHairline(),
          EditorialIndexRow(
            index: '07',
            icon: AnikumoIcons.download_outlined,
            title: S.t('下载设置'),
            subtitle: S.t('下载目录与并发选项'),
            onTap: () => context.pushNamed('/settings/download/'),
          ),
          const EditorialHairline(),
          EditorialIndexRow(
            index: '08',
            icon: AnikumoIcons.speed_rounded,
            title: S.t('源站测速排行'),
            subtitle: S.t('规则源与影视源响应时间与成功率排行'),
            onTap: () => context.pushNamed('/settings/toolbox/source-speed'),
          ),
          const EditorialHairline(),
          EditorialIndexRow(
            index: '08b',
            icon: Icons.monitor_heart_outlined,
            title: S.t('源站体检报告'),
            subtitle: S.t('所有源健康分汇总，坏源一键停用（不删除）'),
            onTap: () => context.pushNamed('/settings/toolbox/source-health'),
          ),
          const EditorialHairline(),
          EditorialIndexRow(
            index: '08c',
            icon: Icons.history_rounded,
            title: S.t('规则源版本回滚'),
            subtitle: S.t('源更新旧版自动留档，一键回滚；含搜索自动换源设置'),
            onTap: () =>
                context.pushNamed('/settings/toolbox/rule-archive'),
          ),
          const EditorialHairline(),
          EditorialIndexRow(
            index: '09',
            icon: AnikumoIcons.photo_library_outlined,
            title: S.t('截图相册'),
            subtitle: S.t('截图与台词卡按作品分组，批量导出删除'),
            onTap: () =>
                context.pushNamed('/settings/toolbox/screenshot-album'),
          ),
          const EditorialHairline(),
          EditorialIndexRow(
            index: '10',
            icon: AnikumoIcons.image_outlined,
            title: S.t('AI 封面修复'),
            subtitle: S.t('无封面作品生成替代封面，本地缓存可换回'),
            onTap: () => context.pushNamed('/settings/toolbox/cover-repair'),
          ),
          const EditorialHairline(),
          EditorialIndexRow(
            index: '11',
            icon: AnikumoIcons.download_for_offline_rounded,
            title: S.t('离线模式与离线库'),
            subtitle: S.t('一键离线，只看已下载内容'),
            onTap: () =>
                context.pushNamed('/settings/toolbox/offline-library'),
          ),
          const EditorialHairline(),
          EditorialIndexRow(
            index: '12',
            icon: Icons.dns_outlined,
            title: S.t('局域网媒体服务器'),
            subtitle: S.t('浏览 DLNA 服务器文件，播放或下载'),
            onTap: () => context.pushNamed('/settings/toolbox/dlna-media'),
          ),
          const EditorialHairline(),
          // B369 (#13): per-source login state.
          EditorialIndexRow(
            index: '13',
            icon: Icons.cookie_outlined,
            title: S.t('源站登录态'),
            subtitle: S.t('每源独立 Cookie，本机保存可清除'),
            onTap: () =>
                context.pushNamed('/settings/toolbox/plugin-cookies'),
          ),
        ],
      ),
    );
  }
}
