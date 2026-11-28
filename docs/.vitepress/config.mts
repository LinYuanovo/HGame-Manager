import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { defineConfig } from 'vitepress'

// 从项目 pubspec.yaml 读取版本号（取 + 构建号之前的部分），保持文档站与软件版本同步
function readAppVersion(): string {
  try {
    const pubspec = readFileSync(
      resolve(import.meta.dirname, '../../pubspec.yaml'),
      'utf-8',
    )
    const match = pubspec.match(/^version:\s*(\S+)/m)
    if (match) return match[1].split('+')[0]
  } catch {
    // 读取失败时回退到占位版本号
  }
  return '0.0.0'
}

const appVersion = readAppVersion()

// https://vitepress.dev/reference/site-config
export default defineConfig({
  // GitHub Pages 部署在仓库子路径下，必须与仓库名一致
  base: '/HGame-Manager/',
  lang: 'zh-CN',
  title: '黄油仓库',
  description: '基于 Flutter 开发的 Windows 本地 HGame 管理器 —— 使用文档与图文教程',
  cleanUrls: true,
  lastUpdated: true,
  // 本地审阅、验收和工作记录不发布为使用指南，也不参与搜索
  srcExclude: ['dark-theme-preview.html', 'superpowers/**', 'reviews/**', 'work/**', 'validation/**', 'design/**', 'development/*-plan.md', 'development/*-handoff.md'],

  head: [
    ['link', { rel: 'icon', type: 'image/png', href: '/HGame-Manager/logo.png' }],
    ['meta', { name: 'theme-color', content: '#2563EB' }],
  ],

  themeConfig: {
    logo: '/logo.png',
    siteTitle: '黄油仓库',

    nav: [
      { text: '首页', link: '/' },
      { text: '使用指南', link: '/guide/getting-started', activeMatch: '/guide/' },
      { text: '常见问题', link: '/faq' },
      { text: '参与开发', link: '/development/build', activeMatch: '/development/' },
      {
        text: `v${appVersion}`,
        items: [
          { text: '更新日志', link: 'https://github.com/LinYuanovo/HGame-Manager/blob/master/CHANGELOG.md' },
          { text: '下载最新版', link: 'https://github.com/LinYuanovo/HGame-Manager/releases' },
        ],
      },
    ],

    sidebar: {
      '/guide/': [
        {
          text: '快速上手',
          items: [
            { text: '下载与安装', link: '/guide/getting-started' },
            { text: '添加游戏（多种方式）', link: '/guide/add-games' },
            { text: '游戏资料与路径', link: '/guide/game-management' },
          ],
        },
        {
          text: '核心功能',
          items: [
            { text: '检查游戏更新', link: '/guide/check-update' },
            { text: '分类管理', link: '/guide/categories' },
            { text: '存档管理', link: '/guide/saves' },
            { text: '攻略管理', link: '/guide/guide' },
            { text: '导入工具与转区启动', link: '/guide/tools' },
            { text: '自定义管理', link: '/guide/customize' },
            { text: '设置说明', link: '/guide/settings' },
            { text: '通关记录', link: '/guide/cleared' },
            { text: '软件更新', link: '/guide/update-app' },
            { text: 'WebDav', link: '/guide/webdav' },
            { text: '网络代理', link: '/guide/network-proxy' },
          ],
        },
        {
          text: '赞助',
          items: [
            { text: '赞助作者', link: '/guide/sponsor' },
          ],
        },
      ],
      '/development/': [
        {
          text: '参与开发',
          items: [{ text: '从源码构建', link: '/development/build' }],
        },
      ],
    },

    socialLinks: [
      { icon: 'github', link: 'https://github.com/LinYuanovo/HGame-Manager' },
    ],

    search: {
      provider: 'local',
    },

    editLink: {
      pattern: 'https://github.com/LinYuanovo/HGame-Manager/edit/master/docs/:path',
      text: '在 GitHub 上编辑此页',
    },

    footer: {
      message: '基于 AGPL-3.0 许可发布',
      copyright: 'Copyright © LinYuanovo',
    },

    // 中文界面文案
    outline: { label: '本页目录' },
    docFooter: { prev: '上一页', next: '下一页' },
    lastUpdatedText: '最后更新',
    returnToTopLabel: '回到顶部',
    sidebarMenuLabel: '菜单',
    darkModeSwitchLabel: '外观',
    lightModeSwitchTitle: '切换到浅色模式',
    darkModeSwitchTitle: '切换到深色模式',
    notFound: {
      title: '页面不存在',
      quote: '你要找的页面可能已被移动或删除。',
      linkLabel: '返回首页',
      linkText: '返回首页',
    },
  },
})
