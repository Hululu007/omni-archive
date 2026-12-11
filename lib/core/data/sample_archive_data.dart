import 'package:flutter/material.dart';

import '../models/archive_item.dart';
import '../models/media_mode.dart';

/// Original offline sample catalog so that the clean Open-Source build is
/// immediately explorable across all 4 modes (Novel, Manga, Video, Anime)
/// without bundling any third-party copyrighted sources or URLs.
abstract final class SampleArchiveData {
  static List<MediaArchiveItem> buildInitialItems() => [
    // ======================== NOVEL (立体书架) ========================
    const MediaArchiveItem(
      id: 'sample_nv_1',
      numericCode: 1,
      mode: MediaMode.novel,
      title: '月光航线',
      creator: '林见舟',
      sourceId: 'builtin_sample',
      sourceLabel: '文库示范',
      statusLabel: '连载中',
      year: '2026',
      rating: '9.2',
      badge: 'WK',
      description:
          '在潮汐暂停的港湾城市，每逢满月便会有一班驶向旧世界灯塔的夜航船。见习档案员苏晴在整理泛黄的航海志时，发现船票背面的编号与失踪多年的兄长笔记完全吻合。',
      tags: ['轻小说', '奇幻', '日常', '文库示范'],
      accentColor: Color(0xFF1F242B),
      secondaryColor: Color(0xFF566375),
      inShelf: false,
      category: '轻小说',
      progress: 0.34,
      isSample: true,
      lines: [
        MediaTrackLine(
          id: 'vol_1',
          label: '第一卷 · 雾港启程',
          entries: [
            MediaEntry(
              id: 'nv1_c1',
              index: 0,
              volumeTitle: '第一卷 · 雾港启程',
              title: '第一章 奶白灯光下的旧档案室',
              contentText: '''微光穿过高窗与百叶帘，在暖白色的档案桌面上切出一道细长的影子。

苏晴将最后一册用棉线装订的航海日志推回木架。书脊上的编号被岁月磨得发白，只剩下一枚极小的圆点标记，像是有人在漫长旅途中留下的逗号。

「编号 NV-00001，已归档。」她在索引卡上轻轻写下日期，钢笔尖划过微粗糙的道林纸，发出沙沙的声响。

窗外传来低沉的汽笛。那并不是常规货运渡轮的频段——音色更暖，更慢，仿佛从厚重的旧胶片里渗出来一般。港口雾气正顺着防波堤漫上石阶，整座城市的霓虹都被揉成了一层安静的奶白玻璃。

桌角的煤油台灯微微晃了一下。压在镇纸底下的旧船票忽然翻过一角，背面浮现出工整的等宽铅字：

DEPARTURE / 23:40 · PIER 04

她抬头望向钟楼。距离发船，只剩下二十分钟。''',
            ),
            MediaEntry(
              id: 'nv1_c2',
              index: 1,
              volumeTitle: '第一卷 · 雾港启程',
              title: '第二章 四号码头的银色栏杆',
              contentText: '''夜风沿着栈桥吹来，带着湿润的海盐与旧书页特有的松木气味。

四号码头平时早已停用，可今晚却亮着一排低矮的暖白廊灯。雾霭之中，一艘通体洁白的旧式双层客轮正静静停泊，船舷上没有华丽的霓虹招牌，只印着极克制的编号：WK-00001。

检票口站着一名戴银丝眼镜的年轻乘务员，制服剪裁得像一本精装书的护封。

「晚上好，档案员小姐。」他接过船票，在边缘轻轻打下一个圆孔，「你的座位在二层左舷阅览室，茶已经泡好了。」

「这艘船究竟开往哪里？」苏晴忍不住问。

乘务员抬手指了指雾气深处若隐若现的灯塔微光，微笑着说：「去往所有尚未写完的故事停靠的地方。」''',
            ),
            MediaEntry(
              id: 'nv1_c3',
              index: 2,
              volumeTitle: '第一卷 · 雾港启程',
              title: '第三章 左舷阅览室的玻璃海',
              contentText: '''船身离开码头时几乎没有颠簸，只有细微的震动透过地板传到指尖，像翻动厚纸书时纸页滑过掌心的触感。

二层阅览室比想象中宽敞得多。整面墙排列着斜角书架，每一本书都包着统一制式的米白护封，书脊上印着竖排书名与序号。

当船驶出防波堤，海面忽然平静得如同一块巨大的磨砂玻璃，倒映着满天清晰的星图。

苏晴翻开随身携带的笔记本，在最新一页写下第一行观察记录——这趟航行，才刚刚开始。''',
            ),
          ],
        ),
      ],
    ),
    const MediaArchiveItem(
      id: 'sample_nv_2',
      numericCode: 2,
      mode: MediaMode.novel,
      title: '玻璃海纪事',
      creator: '沈疏桐',
      sourceId: 'builtin_sample',
      sourceLabel: '文库示范',
      statusLabel: '已完结',
      isComplete: true,
      year: '2025',
      rating: '8.9',
      badge: 'WK',
      description: '一座漂浮在静止洋面上的气象观测站，与三名记录云层形状的少女。',
      tags: ['治愈', '科幻', '群像'],
      accentColor: Color(0xFF283A3E),
      secondaryColor: Color(0xFF6B8A91),
      inShelf: false,
      category: '轻小说',
      progress: 0.72,
      isSample: true,
      lines: [
        MediaTrackLine(
          id: 'vol_1',
          label: '全一卷',
          entries: [
            MediaEntry(
              id: 'nv2_c1',
              index: 0,
              volumeTitle: '全一卷',
              title: '序幕 晴空气压计',
              contentText: '''清晨六点十五分，气压计的黄铜指针停在 1013.2 百帕。

观测站的玻璃走廊上结了一层薄霜，阳光斜射进来，在米白地板上折射出细微的虹彩。

今天的海面依然没有任何浪峰，只有远方水平线上缓缓移动的积云，提醒着人们时间仍在安静地向前流淌。''',
            ),
          ],
        ),
      ],
    ),
    const MediaArchiveItem(
      id: 'sample_nv_3',
      numericCode: 3,
      mode: MediaMode.novel,
      title: '星尘邮局',
      creator: '许白川',
      sourceId: 'builtin_sample',
      sourceLabel: 'Legado 示范',
      statusLabel: '连载中',
      year: '2026',
      rating: '9.0',
      badge: 'LG',
      description: '专职投递「未寄出之信」的山间邮局，在四季更迭里打捞被遗忘的约定。',
      tags: ['物语', '书信', '治愈'],
      accentColor: Color(0xFF3E2D28),
      secondaryColor: Color(0xFF8C695B),
      inShelf: false,
      category: '日常',
      progress: 0.15,
      isSample: true,
      lines: [
        MediaTrackLine(
          id: 'vol_1',
          label: '第一卷',
          entries: [
            MediaEntry(
              id: 'nv3_c1',
              index: 0,
              volumeTitle: '第一卷',
              title: '第一封信 寄给十年后的秋分',
              contentText: '''邮戳落下时发出清脆的一声咔哒。

信封表面没有贴邮票，只在右上角盖着一枚黑色的星尘印章。山谷里起风了，松针落在木质信箱的屋檐上，像一场安静的雨。''',
            ),
          ],
        ),
      ],
    ),
    const MediaArchiveItem(
      id: 'sample_nv_4',
      numericCode: 4,
      mode: MediaMode.novel,
      title: '风经过山谷',
      creator: '陆遥',
      sourceId: 'builtin_sample',
      sourceLabel: '文库示范',
      statusLabel: '已完结',
      isComplete: true,
      year: '2024',
      rating: '8.7',
      badge: 'WK',
      description: '沿着废弃铁道徒步穿越十二座小站，收集旧时刻表与地方风物的慢旅行小说。',
      tags: ['公路', '旅行', '铁道'],
      accentColor: Color(0xFF2B3A2E),
      secondaryColor: Color(0xFF6B856E),
      inShelf: false,
      category: '轻小说',
      isSample: true,
      lines: [
        MediaTrackLine(
          id: 'vol_1',
          label: '第一卷',
          entries: [
            MediaEntry(
              id: 'nv4_c1',
              index: 0,
              volumeTitle: '第一卷',
              title: '第一站 杉木站台',
              contentText: '''锈迹斑斑的站牌在下午三点的日光下显得格外温和。站台长椅上放着一本被翻卷了边角的列车时刻表。''',
            ),
          ],
        ),
      ],
    ),

    // ======================== MANGA (立体漫画书架) ========================
    const MediaArchiveItem(
      id: 'sample_mg_1',
      numericCode: 101,
      mode: MediaMode.manga,
      title: '白昼电车奇谭',
      creator: '青木未央',
      sourceId: 'builtin_sample',
      sourceLabel: 'Venera 示范',
      statusLabel: '连载至 第 24 话',
      year: '2026',
      rating: '9.4',
      badge: 'VN',
      description: '每到正午十二点整，高架桥上就会驶过一列只载着城市幻影的银白色电车。',
      tags: ['青年漫', '幻想', '都市', '条漫/页漫'],
      accentColor: Color(0xFF1F2735),
      secondaryColor: Color(0xFF5D769C),
      inShelf: false,
      category: '追更中',
      progress: 0.45,
      isSample: true,
      lines: [
        MediaTrackLine(
          id: 'mg_main',
          label: '连载话次',
          entries: [
            MediaEntry(
              id: 'mg1_ep1',
              index: 0,
              title: '第 01 话 十二点的银色站台',
              imageUrls: [
                'procedural://manga/panel_1/第 01 话 · 分镜 01/高架站台上的正午强光',
                'procedural://manga/panel_2/第 01 话 · 分镜 02/白昼电车静静滑入月台',
                'procedural://manga/panel_3/第 01 话 · 分镜 03/车门开启 · 失重的风',
                'procedural://manga/panel_4/第 01 话 · 分镜 04/「请问，下一站是海边吗？」',
              ],
            ),
            MediaEntry(
              id: 'mg1_ep2',
              index: 1,
              title: '第 02 话 穿过玻璃云海',
              imageUrls: [
                'procedural://manga/panel_5/第 02 话 · 分镜 01/高空轨道与云层阴影',
                'procedural://manga/panel_6/第 02 话 · 分镜 02/车厢内的旧画册与窗景',
                'procedural://manga/panel_7/第 02 话 · 分镜 03/跨页大景 · 海岸线的钟楼',
              ],
            ),
          ],
        ),
      ],
    ),
    const MediaArchiveItem(
      id: 'sample_mg_2',
      numericCode: 102,
      mode: MediaMode.manga,
      title: '旧书街的猫与放大镜',
      creator: '南野织',
      sourceId: 'builtin_sample',
      sourceLabel: 'Venera 示范',
      statusLabel: '单行本 3 卷',
      year: '2025',
      rating: '9.1',
      badge: 'VN',
      description: '神保町风格的古书店日常推理，每卷收录四桩围绕绝版插画集的小谜题。',
      tags: ['日常', '推理', '古书'],
      accentColor: Color(0xFF423326),
      secondaryColor: Color(0xFF9E7F61),
      inShelf: false,
      category: '追更中',
      progress: 0.2,
      isSample: true,
      lines: [
        MediaTrackLine(
          id: 'mg2_main',
          label: '单行本',
          entries: [
            MediaEntry(
              id: 'mg2_ep1',
              index: 0,
              title: '第 01 话 夹在初版书里的车票',
              imageUrls: [
                'procedural://manga/cat_1/第 01 话 · 01/阳光洒满旧书架的午后',
                'procedural://manga/cat_2/第 01 话 · 02/三花猫踩住泛黄的扉页',
                'procedural://manga/cat_3/第 01 话 · 03/放大镜下的微缩铅印编号',
              ],
            ),
          ],
        ),
      ],
    ),
    const MediaArchiveItem(
      id: 'sample_mg_3',
      numericCode: 103,
      mode: MediaMode.manga,
      title: '机械温室物语',
      creator: '白石千夏',
      sourceId: 'builtin_sample',
      sourceLabel: '本地 CBZ 示范',
      statusLabel: '已完结',
      isComplete: true,
      year: '2025',
      rating: '8.8',
      badge: 'CBZ',
      description: '极简钢笔画风，讲述发条植物学家在穹顶玻璃温室内修复失传物种的故事。',
      tags: ['钢笔画', '科幻', '植物'],
      accentColor: Color(0xFF23382C),
      secondaryColor: Color(0xFF5B8C70),
      inShelf: false,
      category: '已收藏',
      isSample: true,
      lines: [
        MediaTrackLine(
          id: 'mg3_main',
          label: '全一卷',
          entries: [
            MediaEntry(
              id: 'mg3_ep1',
              index: 0,
              title: '序章 穹顶下的第一朵花',
              imageUrls: [
                'procedural://manga/bot_1/序章 · 01/铜制齿轮与透明玻璃穹顶',
                'procedural://manga/bot_2/序章 · 02/清晨自动喷雾系统启动',
              ],
            ),
          ],
        ),
      ],
    ),

    // ======================== VIDEO (立体光盘匣) ========================
    const MediaArchiveItem(
      id: 'sample_vd_1',
      numericCode: 201,
      mode: MediaMode.video,
      title: '静海长镜头',
      creator: '陈屿 · 导演剪辑版',
      sourceId: 'builtin_sample',
      sourceLabel: 'HPP 示范',
      statusLabel: '4K REMUX',
      isComplete: true,
      year: '2026',
      rating: '9.1',
      badge: '4K BD',
      description:
          '一部以胶片颗粒感与克制配乐闻名的海岸公路电影。导入 HGhub HPP 1.0 插件后，可直接在同款光盘匣中检索并播放线上多线路 HLS/MP4 片源。',
      tags: ['剧情', '4K', '胶片', '多线路示范'],
      accentColor: Color(0xFF1A222B),
      secondaryColor: Color(0xFF4A6885),
      inShelf: false,
      category: '电影',
      progress: 0.42,
      isSample: true,
      lines: [
        MediaTrackLine(
          id: 'line_4k',
          label: '蓝光主线 · 4K',
          entries: [
            MediaEntry(
              id: 'vd1_e1',
              index: 0,
              title: '正片 · 导演剪辑版 (128m)',
              durationLabel: '02:08:14',
              lineName: '蓝光主线 · 4K',
            ),
            MediaEntry(
              id: 'vd1_e2',
              index: 1,
              title: '幕后特辑 · 海岸胶片摄影笔记',
              durationLabel: '00:24:30',
              lineName: '蓝光主线 · 4K',
            ),
          ],
        ),
        MediaTrackLine(
          id: 'line_hls',
          label: '备用线路 · HLS',
          entries: [
            MediaEntry(
              id: 'vd1_e1_b',
              index: 0,
              title: '正片 · 1080P 流媒体版',
              durationLabel: '02:08:14',
              lineName: '备用线路 · HLS',
            ),
          ],
        ),
      ],
    ),
    const MediaArchiveItem(
      id: 'sample_vd_2',
      numericCode: 202,
      mode: MediaMode.video,
      title: '午夜建筑巡礼',
      creator: 'NHK 风格纪录片',
      sourceId: 'builtin_sample',
      sourceLabel: 'HPP 示范',
      statusLabel: '全 6 集',
      isComplete: true,
      year: '2025',
      rating: '9.3',
      badge: 'DOLBY',
      description: '用极简固定机位记录亚洲六座现代美术馆与图书馆在闭馆后的光影呼吸。',
      tags: ['纪录片', '建筑', '美学'],
      accentColor: Color(0xFF2D2A26),
      secondaryColor: Color(0xFF8C7E6A),
      inShelf: false,
      category: '纪录片',
      progress: 0.66,
      isSample: true,
      lines: [
        MediaTrackLine(
          id: 'line_doc',
          label: '高清主线',
          entries: [
            MediaEntry(id: 'vd2_e1', index: 0, title: '第 01 集 混凝土与自然光', durationLabel: '46:10'),
            MediaEntry(id: 'vd2_e2', index: 1, title: '第 02 集 海岸图书馆', durationLabel: '48:05'),
            MediaEntry(id: 'vd2_e3', index: 2, title: '第 03 集 木构茶室的阴影', durationLabel: '44:22'),
          ],
        ),
      ],
    ),
    const MediaArchiveItem(
      id: 'sample_vd_3',
      numericCode: 203,
      mode: MediaMode.video,
      title: '雨季列车时刻',
      creator: '高桥诚',
      sourceId: 'builtin_sample',
      sourceLabel: 'HPP 示范',
      statusLabel: '全 10 集',
      year: '2026',
      rating: '8.8',
      badge: '1080P',
      description: '十个雨夜，十段发生在地方支线末班车上的温柔对话。',
      tags: ['日剧', '治愈', '单元剧'],
      accentColor: Color(0xFF213130),
      secondaryColor: Color(0xFF537D7A),
      inShelf: false,
      category: '剧集',
      isSample: true,
      lines: [
        MediaTrackLine(
          id: 'line_jp',
          label: '主线',
          entries: [
            MediaEntry(id: 'vd3_e1', index: 0, title: '第 01 集 梅雨始发车', durationLabel: '52:00'),
            MediaEntry(id: 'vd3_e2', index: 1, title: '第 02 集 忘在行李架上的雨伞', durationLabel: '50:18'),
          ],
        ),
      ],
    ),

    // ======================== ANIME (蓝光番剧光盘匣) ========================
    const MediaArchiveItem(
      id: 'sample_an_1',
      numericCode: 301,
      mode: MediaMode.anime,
      title: '苍穹绘本馆',
      creator: 'Studio Alba · 全 12 话',
      sourceId: 'builtin_sample',
      sourceLabel: '番剧示范',
      statusLabel: '更新至 第 08 话',
      year: '2026 秋',
      rating: '9.5',
      badge: 'BD-BOX',
      description:
          '高空浮岛上的绘本修复师与会说话的光学放映机，每话修复一部被世界遗忘的彩色胶片童话。',
      tags: ['原创番剧', '奇幻', '蓝光无修', '周六更新'],
      accentColor: Color(0xFF1E2D40),
      secondaryColor: Color(0xFF6B93C2),
      inShelf: false,
      category: '本季追番',
      progress: 0.67,
      isSample: true,
      lines: [
        MediaTrackLine(
          id: 'an_bd',
          label: '线路一 · 蓝光直链',
          entries: [
            MediaEntry(id: 'an1_e1', index: 0, title: '第 01 话 漂浮于云端的档案室', durationLabel: '24:00', lineName: '线路一 · 蓝光直链'),
            MediaEntry(id: 'an1_e2', index: 1, title: '第 02 话 银盐胶片里的夏夜', durationLabel: '24:00', lineName: '线路一 · 蓝光直链'),
            MediaEntry(id: 'an1_e3', index: 2, title: '第 03 话 转动光盘的少女', durationLabel: '24:00', lineName: '线路一 · 蓝光直链'),
            MediaEntry(id: 'an1_e4', index: 3, title: '第 04 话 遗落于海雾中的配乐', durationLabel: '24:00', lineName: '线路一 · 蓝光直链'),
          ],
        ),
        MediaTrackLine(
          id: 'an_bak',
          label: '线路二 · 动漫备用',
          entries: [
            MediaEntry(id: 'an1_e1_b', index: 0, title: '第 01 话 漂浮于云端的档案室', durationLabel: '24:00', lineName: '线路二 · 动漫备用'),
            MediaEntry(id: 'an1_e2_b', index: 1, title: '第 02 话 银盐胶片里的夏夜', durationLabel: '24:00', lineName: '线路二 · 动漫备用'),
          ],
        ),
      ],
    ),
    const MediaArchiveItem(
      id: 'sample_an_2',
      numericCode: 302,
      mode: MediaMode.anime,
      title: '白纸交响曲',
      creator: 'Kyoto Atelier · 剧场版',
      sourceId: 'builtin_sample',
      sourceLabel: '番剧示范',
      statusLabel: '剧场版 BD',
      isComplete: true,
      year: '2025',
      rating: '9.4',
      badge: 'MOVIE',
      description: '围绕高中管弦乐部秋季公演展开的青春音乐剧场版，全片采用柔和的纸纹渲染质感。',
      tags: ['音乐', '青春', '剧场版'],
      accentColor: Color(0xFF3A2838),
      secondaryColor: Color(0xFF9C7097),
      inShelf: false,
      category: '剧场收藏',
      progress: 0.28,
      isSample: true,
      lines: [
        MediaTrackLine(
          id: 'an2_bd',
          label: '剧场版正片',
          entries: [
            MediaEntry(id: 'an2_e1', index: 0, title: '正片 · 剧场版完全盘 (106m)', durationLabel: '01:46:12'),
            MediaEntry(id: 'an2_e2', index: 1, title: '映像特典 · 音乐厅录音花絮', durationLabel: '00:18:40'),
          ],
        ),
      ],
    ),
    const MediaArchiveItem(
      id: 'sample_an_3',
      numericCode: 303,
      mode: MediaMode.anime,
      title: '星环观测者 2099',
      creator: 'Orbit Works · 24 话',
      sourceId: 'builtin_sample',
      sourceLabel: '番剧示范',
      statusLabel: '已完结',
      isComplete: true,
      year: '2025',
      rating: '9.0',
      badge: 'BD-BOX',
      description: '在土星环外缘的光学中继站上，少年少女们用旧式光盘记录来自地球的百年延迟电波。',
      tags: ['科幻', '宇宙', '完结番'],
      accentColor: Color(0xFF1D2433),
      secondaryColor: Color(0xFF6376A3),
      inShelf: false,
      category: '本季追番',
      isSample: true,
      lines: [
        MediaTrackLine(
          id: 'an3_bd',
          label: 'BD 全集',
          entries: [
            MediaEntry(id: 'an3_e1', index: 0, title: '第 01 话 延迟八十分钟的早安', durationLabel: '24:10'),
            MediaEntry(id: 'an3_e2', index: 1, title: '第 02 话 冰晶轨道', durationLabel: '24:05'),
          ],
        ),
      ],
    ),
  ];
}
