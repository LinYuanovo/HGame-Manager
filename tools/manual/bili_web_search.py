from functools import reduce
from hashlib import md5
import urllib.parse
import time
import requests
import json
import os
from pathlib import Path

# WBI签名相关常量
MIXIN_KEY_ENC_TAB = [
    46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, 27, 43, 5, 49,
    33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13, 37, 48, 7, 16, 24, 55, 40,
    61, 26, 17, 0, 1, 60, 51, 30, 4, 22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11,
    36, 20, 34, 44, 52
]

# 认证信息仅从当前进程环境读取。
COOKIE = os.environ.get('HGM_BILI_COOKIE', '')

HEADERS = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
    'Referer': 'https://www.bilibili.com/',
    'Cookie': COOKIE
}


def get_mixin_key(orig: str) -> str:
    """对 img_key 和 sub_key 进行字符顺序打乱编码"""
    return reduce(lambda s, i: s + orig[i], MIXIN_KEY_ENC_TAB, '')[:32]


def enc_wbi(params: dict, img_key: str, sub_key: str) -> dict:
    """为请求参数进行 wbi 签名"""
    mixin_key = get_mixin_key(img_key + sub_key)
    curr_time = round(time.time())
    params['wts'] = curr_time
    params = dict(sorted(params.items()))
    params = {
        k: ''.join(filter(lambda chr: chr not in "!'()*", str(v)))
        for k, v in params.items()
    }
    query = urllib.parse.urlencode(params)
    wbi_sign = md5((query + mixin_key).encode()).hexdigest()
    params['w_rid'] = wbi_sign
    return params


def get_wbi_keys() -> tuple:
    """获取最新的 img_key 和 sub_key"""
    resp = requests.get('https://api.bilibili.com/x/web-interface/nav', headers=HEADERS)
    resp.raise_for_status()
    json_content = resp.json()
    img_url: str = json_content['data']['wbi_img']['img_url']
    sub_url: str = json_content['data']['wbi_img']['sub_url']
    img_key = img_url.rsplit('/', 1)[1].split('.')[0]
    sub_key = sub_url.rsplit('/', 1)[1].split('.')[0]
    return img_key, sub_key


def search_article(keyword: str, page: int = 1, order: str = 'totalrank') -> dict:
    """
    搜索B站专栏文章
    
    Args:
        keyword: 搜索关键词
        page: 页码，默认第1页
        order: 排序方式
            - totalrank: 综合排序（默认）
            - click: 最多点击
            - pubdate: 最新发布
            - stow: 最多收藏
            - scores: 最多评论
            - attention: 最多喜欢
    
    Returns:
        搜索结果字典
    """
    img_key, sub_key = get_wbi_keys()
    
    params = {
        'search_type': 'article',
        'keyword': keyword,
        'page': page,
        'order': order
    }
    
    signed_params = enc_wbi(params, img_key, sub_key)
    
    url = 'https://api.bilibili.com/x/web-interface/wbi/search/type'
    resp = requests.get(url, params=signed_params, headers=HEADERS)
    resp.raise_for_status()
    return resp.json()


def format_article_result(article: dict) -> dict:
    """格式化单篇文章结果"""
    return {
        '标题': article.get('title', '').replace('<em class="keyword">', '').replace('</em>', ''),
        '作者': article.get('author', ''),
        '专栏ID': article.get('id', ''),
        '阅读量': article.get('view', 0),
        '评论数': article.get('review', 0),
        '收藏数': article.get('like', 0),
        '发布时间': time.strftime('%Y-%m-%d %H:%M:%S', time.localtime(article.get('pubdate', 0))),
        '摘要': article.get('desc', '')[:100] + '...' if len(article.get('desc', '')) > 100 else article.get('desc', ''),
        '链接': f"https://www.bilibili.com/read/cv{article.get('id', '')}"
    }


def main():
    keyword = '绯月仙行录'
    
    print(f"搜索关键词: {keyword}")
    print(f"搜索类型: 专栏 (article)")
    print("-" * 50)
    
    try:
        result = search_article(keyword)
        
        if result.get('code') != 0:
            print(f"搜索失败: {result.get('message', '未知错误')}")
            return
        
        data = result.get('data', {})
        articles = data.get('result', [])
        
        print(f"共找到 {data.get('numResults', 0)} 条结果")
        print(f"当前第 {data.get('page', 1)} 页，共 {data.get('numPages', 1)} 页")
        print("-" * 50)
        
        if not articles:
            print("未找到相关专栏文章")
            return
        
        for i, article in enumerate(articles, 1):
            formatted = format_article_result(article)
            print(f"\n[{i}] {formatted['标题']}")
            print(f"    作者: {formatted['作者']}")
            print(f"    阅读: {formatted['阅读量']} | 评论: {formatted['评论数']} | 收藏: {formatted['收藏数']}")
            print(f"    发布: {formatted['发布时间']}")
            print(f"    摘要: {formatted['摘要']}")
            print(f"    链接: {formatted['链接']}")
        
        # 保存原始结果到JSON文件
        output_dir = Path(__file__).resolve().parents[2] / 'build' / 'manual-output'
        output_dir.mkdir(parents=True, exist_ok=True)
        output_file = output_dir / 'search_result.json'
        with open(output_file, 'w', encoding='utf-8') as f:
            json.dump(result, f, ensure_ascii=False, indent=2)
        print(f"\n原始结果已保存到: {output_file}")
        
    except requests.exceptions.RequestException as e:
        print(f"请求错误: {e}")
    except Exception as e:
        print(f"发生错误: {e}")


if __name__ == '__main__':
    main()
