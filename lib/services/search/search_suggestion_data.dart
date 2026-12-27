// B362 (#53): lookup tables for search suggestions,
// stored as compact "key:value" strings so the maps
// stay small in source. Parsed once, lazily.

Map<String, String> _parseTable(String raw) => {
  for (final token in raw.split(' '))
    if (token.contains(':')) token.split(':').first: token.split(':').last,
};

final Map<String, String> kanaRomajiTable = _parseTable(
  'あ:a い:i う:u え:e お:o か:ka き:ki く:ku け:ke こ:ko さ:sa し:shi '
  'す:su せ:se そ:so た:ta ち:chi つ:tsu て:te と:to な:na に:ni ぬ:nu ね:ne '
  'の:no は:ha ひ:hi ふ:fu へ:he ほ:ho ま:ma み:mi む:mu め:me も:mo や:ya '
  'ゆ:yu よ:yo ら:ra り:ri る:ru れ:re ろ:ro わ:wa を:wo ん:n が:ga ぎ:gi '
  'ぐ:gu げ:ge ご:go ざ:za じ:ji ず:zu ぜ:ze ぞ:zo だ:da ぢ:ji づ:zu で:de '
  'ど:do ば:ba び:bi ぶ:bu べ:be ぼ:bo ぱ:pa ぴ:pi ぷ:pu ぺ:pe ぽ:po ゃ:ya '
  'ゅ:yu ょ:yo ぁ:a ぃ:i ぅ:u ぇ:e ぉ:o ー: ',
);

/// Pinyin (no tones) for common title hanzi. Coverage
/// is partial on purpose: uncovered characters simply
/// do not participate instead of guessing a reading.
final Map<String, String> hanziPinyinTable = _parseTable(
  '进:jin 击:ji 的:de 巨:ju 人:ren 鬼:gui 灭:mie 之:zhi 刃:ren 咒:zhou 术:shu 回:hui '
  '战:zhan 海:hai 贼:zei 王:wang 火:huo 影:ying 忍:ren 者:zhe 死:si 神:shen 龙:long 珠:zhu '
  '钢:gang 炼:lian 金:jin 师:shi 银:yin 魂:hun 妖:yao 尾:wei 巴:ba 黑:hei 执:zhi 事:shi '
  '全:quan 职:zhi 猎:lie 手:shou 名:ming 侦:zhen 探:tan 柯:ke 南:nan 哆:duo 啦:la 梦:meng '
  '樱:ying 桃:tao 小:xiao 丸:wan 子:zi 蜡:la 笔:bi 新:xin 一:yi 家:jia 庭:ting 教:jiao '
  '间:jian 谍:die 过:guo 葬:zang 送:song 芙:fu 莉:li 莲:lian 夏:xia 目:mu 友:you 帐:zhang '
  '灵:ling 能:neng 百:bai 分:fen 路:lu 甲:jia 学:xue 院:yuan 英:ying 雄:xiong 我:wo 青:qing '
  '春:chun 恋:lian 爱:ai 物:wu 语:yu 刀:dao 剑:jian 域:yu 从:cong 零:ling 开:kai 始:shi '
  '异:yi 世:shi 界:jie 生:sheng 活:huo 魔法:mofa 少:shao 女:nv 圆:yuan 凉:liang 宫:gong 日:ri '
  '忧:you 郁:yu 轻:qing 音:yin 未:wei 闻:wen 花:hua 四:si 月:yue 是:shi 你:ni 谎:huang '
  '言:yan 声:sheng 形:xing 冰:bing 菓:guo 紫:zi 罗:luo 兰:lan 永:yong 恒:heng 园:yuan 京:jing '
  '都:dou 动:dong 画:hua 天:tian 空:kong 城:cheng 千:qian 与:yu 寻:xun 猫:mao 魔:mo 宅:zhai '
  '急:ji 便:bian 风:feng 谷:gu 幽:you 公:gong 主:zhu 红:hong 猪:zhu 崖:ya 上:shang 鱼:yu '
  '姬:ji 起:qi 了:le 辉:hui 夜:ye 借:jie 东:dong 西:xi 阿:a 埃:ai 蒂:di 苍:cang '
  '鹭:lu 年:nian 想:xiang 出:chu 怎:zen 样:yang 铃:ling 芽:ya 旅:lu 气:qi 字:zi 秒:miao '
  '速:su 五:wu 厘:li 米:mi 叶:ye 追:zhui 逐:zhu 繁:fan 星:xing 孩:hai 云:yun 彼:bi '
  '端:duan 约:yue 定:ding 地:di 大:da 棠:tang 哪:na 吒:zha 童:tong 降:jiang 流:liu 浪:lang '
  '球:qiu 三:san 体:ti 话:hua 悟:wu 斗:dou 破:po 穹:qiong 武:wu 乾:qian 坤:kun 凡:fan '
  '修:xiu 仙:xian 传:chuan 诛:zhu 念:nian 完:wan 美:mei 遮:zhe 陆:lu 法:fa 盗:dao 墓:mu '
  '记:ji 吹:chui 灯:deng 庆:qing 余:yu 琅:lang 琊:ya 榜:bang 甄:zhen 嬛:huan 如:ru 懿:yi '
  '延:yan 禧:xi 攻:gong 略:lue 长:chang 安:an 十:shi 二:er 时:shi 辰:chen 隐:yin 秘:mi '
  '角:jiao 落:luo 漫:man 季:ji 节:jie 山:shan 情:qing 烟:yan 去:qu 有:you 方:fang 华:hua '
  '录:lu 知:zhi 否:fou 应:ying 绿:lv 肥:fei 瘦:shou 诀:jue 汉:han 灿:can 烂:lan 沉:chen '
  '香:xiang 屑:xie 烬:jin 明:ming 凤:feng 行:xing 墨:mo 雨:yu 雪:xue 中:zhong 悍:han 来:lai '
  '下:xia 镇:zhen 街:jie 狐:hu 娘:niang 刺:ci 客:ke 伍:wu 六:liu 七:qi 理:li 寺:si '
  '志:zhi 非:fei 哉:zai 万:wan 圣:sheng 光:guang 代:dai 笼:long 吞:tun 噬:shi 护:hu 镖:biao '
  '玉:yu 秀:xiu 九:jiu 歌:ge 秦:qin 江:jiang 湖:hu 不:bu 良:liang 番:fan 宰:zai 元:yuan '
  '尊:zun 巅:dian 峰:feng 逆:ni 邪:xie 绝:jue 太:tai 古:gu 帝:di 无:wu 混:hun 沌:dun '
  '初:chu ',
);
