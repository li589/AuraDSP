export const chapters = [
  {
    id: 'connect',
    num: '01',
    name: '连接',
    short: '连接',
    title: ['信号，', '从这里进入。'],
    description: '连接章节框架已就绪，详细说明将在后续补充。',
    hint: '进入链路',
    tag: '信号入口',
    spots: [
      {
        id: 'system-input',
        name: '系统输入',
        text: '系统输入锚点已预留，详细说明将在后续补充。',
      },
      {
        id: 'engine-entry',
        name: '引擎入口',
        text: '引擎入口锚点已预留，详细说明将在后续补充。',
      },
    ],
  },
  {
    id: 'capture',
    num: '02',
    name: '捕获',
    short: '捕获',
    title: ['先看见', '声音的来处。'],
    description: '捕获章节框架已就绪，详细说明将在后续补充。',
    hint: '查看来源',
    tag: '声音捕获',
    spots: [
      {
        id: 'capture-port',
        name: '捕获端口',
        text: '捕获端口锚点已预留，详细说明将在后续补充。',
      },
      {
        id: 'device-route',
        name: '设备路径',
        text: '设备路径锚点已预留，详细说明将在后续补充。',
      },
    ],
  },
  {
    id: 'preamp',
    num: '03',
    name: '前级',
    short: '前级',
    title: ['先清理，', '再修饰。'],
    description: '前级章节框架已就绪，详细说明将在后续补充。',
    hint: '先清后调',
    tag: '清理修饰',
    spots: [
      {
        id: 'gate',
        name: '门限',
        text: '门限锚点已预留，详细说明将在后续补充。',
      },
      {
        id: 'filter',
        name: '滤波',
        text: '滤波锚点已预留，详细说明将在后续补充。',
      },
    ],
  },
  {
    id: 'rack',
    num: '04',
    name: '机架',
    short: '机架',
    title: ['每一步，', '都能单独改。'],
    description: '机架章节框架已就绪，详细说明将在后续补充。',
    hint: '单独调整',
    tag: '模块机架',
    spots: [
      {
        id: 'unit-slot',
        name: '单元槽位',
        text: '单元槽位锚点已预留，详细说明将在后续补充。',
      },
      {
        id: 'chain-order',
        name: '链路顺序',
        text: '链路顺序锚点已预留，详细说明将在后续补充。',
      },
    ],
  },
  {
    id: 'processing',
    num: '05',
    name: '处理',
    short: '处理',
    title: ['频响、卷积', '与空间。'],
    description: '处理章节框架已就绪，详细说明将在后续补充。',
    hint: '塑形定位',
    tag: '频域空间',
    spots: [
      {
        id: 'eq',
        name: '均衡',
        text: '均衡锚点已预留，详细说明将在后续补充。',
      },
      {
        id: 'convolver',
        name: '卷积',
        text: '卷积锚点已预留，详细说明将在后续补充。',
      },
      {
        id: 'spatial',
        name: '空间',
        text: '空间锚点已预留，详细说明将在后续补充。',
      },
    ],
  },
  {
    id: 'plugins',
    num: '06',
    name: '扩展',
    short: '扩展',
    title: ['插件，', '接在同一链路。'],
    description: '扩展章节框架已就绪，详细说明将在后续补充。',
    hint: '同一路径',
    tag: '插件链路',
    spots: [
      {
        id: 'plugin-host',
        name: '插件宿主',
        text: '插件宿主锚点已预留，详细说明将在后续补充。',
      },
      {
        id: 'plugin-slot',
        name: '插件槽位',
        text: '插件槽位锚点已预留，详细说明将在后续补充。',
      },
    ],
  },
  {
    id: 'output',
    num: '07',
    name: '输出',
    short: '输出',
    title: ['峰值，', '在越界前停住。'],
    description: '输出章节框架已就绪，详细说明将在后续补充。',
    hint: '守住峰值',
    tag: '输出安全',
    spots: [
      {
        id: 'output-bus',
        name: '输出总线',
        text: '输出总线锚点已预留，详细说明将在后续补充。',
      },
      {
        id: 'limiter',
        name: '限幅',
        text: '限幅锚点已预留，详细说明将在后续补充。',
      },
    ],
  },
  {
    id: 'engine',
    num: '08',
    name: '内核',
    short: '内核',
    title: ['64 位', '实时处理。'],
    description: '内核章节框架已就绪，详细说明将在后续补充。',
    hint: '查看核心',
    tag: '内核结构',
    spots: [
      {
        id: 'dsp-core',
        name: '处理核心',
        text: '处理核心锚点已预留，详细说明将在后续补充。',
      },
      {
        id: 'memory',
        name: '内存',
        text: '内存锚点已预留，详细说明将在后续补充。',
      },
      {
        id: 'clock',
        name: '时钟',
        text: '时钟锚点已预留，详细说明将在后续补充。',
      },
    ],
  },
  {
    id: 'platforms',
    num: '09',
    name: '平台',
    short: '平台',
    title: ['同一引擎，', '不同平台。'],
    description: '平台章节框架已就绪，详细说明将在后续补充。',
    hint: '查看平台',
    tag: '平台入口',
    spots: [
      {
        id: 'windows',
        name: 'Windows 平台',
        text: 'Windows 平台锚点已预留，详细说明将在后续补充。',
      },
      {
        id: 'linux',
        name: 'Linux 平台',
        text: 'Linux 平台锚点已预留，详细说明将在后续补充。',
      },
    ],
  },
  {
    id: 'start',
    num: '10',
    name: '开始',
    short: '开始',
    title: ['从一条', '信号链开始。'],
    description: '开始章节框架已就绪，详细说明将在后续补充。',
    hint: '构建链路',
    tag: '开始使用',
    spots: [],
  },
];

export function clamp(value, min = 0, max = 1) {
  return Math.min(max, Math.max(min, value));
}

export function lerp(a, b, t) {
  return a + (b - a) * t;
}

export function chapterPosition(scroll, distance) {
  const safeDistance = Math.max(1, distance);
  const position = clamp(scroll / safeDistance, 0, 10);
  const index = Math.min(9, Math.floor(position));
  const progress = clamp(position - index);
  const overall = position / 10;

  return { index, progress, overall };
}

export function narrativePhase(progress) {
  if (progress < 0.12) return 'entrance';
  if (progress < 0.48) return 'reveal';
  if (progress < 0.70) return 'hold';
  return 'exit';
}

export function getChapterIndex(value) {
  if (typeof value !== 'number' && typeof value !== 'string') return 0;

  if (typeof value === 'string') {
    const input = value.trim();
    if (input === '') return 0;

    const hash = /^#chapter-(\d{1,2})$/.exec(input);
    if (hash) {
      const chapterNumber = Number(hash[1]);
      if (chapterNumber < 1 || chapterNumber > chapters.length) return 0;
      return chapterNumber - 1;
    }
  }

  const index = Number(value);
  if (!Number.isFinite(index) || !Number.isInteger(index)) return 0;
  return clamp(index, 0, chapters.length - 1);
}

export function getChapterById(id) {
  return chapters.findIndex((chapter) => chapter.id === id);
}
