function codeBlockStyles(background, header, border) {
  return {
    pre: `margin:0;padding:16px;border:0;border-radius:0;background-color:${background};font-family:ui-monospace,Menlo,Consolas,monospace;font-size:13px;line-height:28.8px;overflow-x:auto;white-space:pre-wrap;overflow-wrap:anywhere;`,
    '.wf-code-frame': `margin:20px 0;border:1px solid ${border};border-radius:6px;overflow:hidden;background-color:${background};letter-spacing:0;`,
    '.wf-code-header': `padding:8px 12px;background-color:${header};border-bottom:1px solid ${border};font-size:0;line-height:12px;`,
    '.wf-code-dot': 'display:inline-block;width:10px;height:10px;margin-right:5px;border-radius:50%;',
  };
}
const {pre: AZURE_CODE_STYLE, ...AZURE_CODE_FRAME} = codeBlockStyles('#f5f8ff', '#eaf1ff', '#ccdbf3');
const {pre: MONOCHROME_CODE_STYLE, ...MONOCHROME_CODE_FRAME} = codeBlockStyles('#f8f8f8', '#eeeeee', '#d9d9d9');

// Preset IDs are used by saved articles and custom style snapshots.
const ARTICLE_BLUE = '#3B7BF8';
const ARTICLE_BLUE_HALF = 'rgba(59, 123, 248, 0.502)';

function zboxArticleStyle(ink, decorations) {
  const accent = ARTICLE_BLUE;
  const font = '-apple-system,BlinkMacSystemFont,"PingFang SC","Microsoft YaHei",sans-serif';
  const heading = (size, spacing) => `margin:${spacing};color:${accent};font-size:${size}px;font-weight:700;line-height:1.4;`;
  const styles = {
    container: `box-sizing:border-box;max-width:740px;margin:auto;padding:16px;background-color:#ffffff;color:${ink};font-family:${font};font-size:16px;line-height:1.8;overflow-wrap:break-word;`,
    p: 'margin:0 0 16px;line-height:1.8;',
    h1: heading(24, '24px 0'),
    h2: heading(19.2, '24px 0 16px'),
    h3: heading(17.6, '16px 0 12px'),
    h4: heading(17, '20px 0 12px'),
    h5: heading(16, '18px 0 10px'),
    h6: heading(16, '16px 0 8px'),
    strong: `font-weight:700;color:${accent};`,
    em: 'font-style:italic;',
    del: 'text-decoration:line-through;',
    a: `color:${accent};text-decoration:none;border-bottom:1px solid ${accent};`,
    ul: 'margin:20px 0 16px;padding:0;list-style-type:none;',
    ol: 'margin:20px 0 16px;padding:0;list-style-type:none;',
    li: 'clear:both;margin:0 0 10px;line-height:1.8;list-style-type:none;',
    blockquote: `margin:22px 0;padding:14px 16px;color:${ink};`,
    code: `font-family:ui-monospace,Menlo,monospace;font-size:14px;padding:2px 6px;border-radius:4px;background-color:#f1f5f9;color:${accent};`,
    pre: AZURE_CODE_STYLE,
    hr: 'margin:32px 0;border:0;border-top:1px solid #ccd3de;',
    img: 'box-sizing:border-box;display:block;max-width:100%;height:auto;margin:20px auto;border-radius:8px;',
    table: 'width:100%;margin:24px 0;border-collapse:collapse;table-layout:fixed;font-size:15px;',
    th: `padding:9px 12px;text-align:left;color:${ink};`,
    td: 'padding:9px 12px;border-bottom:1px solid #e3e7ee;',
    tr: 'border:0;',
    '.wf-heading-wrap': 'display:block;',
    '.wf-list-marker': `float:left;width:24px;color:${accent};`,
    '.wf-list-body': 'margin-left:24px;overflow:hidden;',
    '.wf-list-bullet': `display:inline-block;width:8px;height:8px;background-color:${accent};vertical-align:middle;`,
    '.wf-list-number': `display:inline-block;color:${accent};font-weight:700;`,
    ...AZURE_CODE_FRAME,
  };
  for (const [selector, css] of Object.entries(decorations)) styles[selector] += css;
  return styles;
}

// 内置文章样式按显示顺序排列。
const STYLES = {
  'wf-business-blue': {
    name: '澄蓝商务',
    englishName: 'Azure Business',
    styles: zboxArticleStyle('#334155', {
      h1: `text-align:center;font-weight:800;border-bottom:3px solid ${ARTICLE_BLUE};padding-bottom:8px;`,
      h2: `display:inline-block;color:#ffffff;background-color:${ARTICLE_BLUE};padding:6px 16px;border-radius:4px;`,
      h3: `border-bottom:1px dashed ${ARTICLE_BLUE_HALF};padding-bottom:4px;`,
      em: 'color:#64748b;',
      blockquote: `margin:24px 0;padding:16px;background-color:#f1f6ff;border-left:6px solid ${ARTICLE_BLUE};border-radius:0 6px 6px 0;color:#475569;font-weight:500;`,
      hr: `border-top:2px dashed ${ARTICLE_BLUE_HALF};`,
      img: 'border:1px solid #ccdbf3;padding:4px;',
      table: 'border:1px solid #ccdbf3;',
      th: `padding:10px;border:1px solid #ccdbf3;color:${ARTICLE_BLUE};background-color:#edf4ff;text-align:center;`,
      td: 'padding:10px;border:1px solid #ccdbf3;',
    }),
  },

  'wf-minimalist-2': {
    name: '鸢尾留白',
    englishName: 'Iris Whitespace',
    styles: zboxArticleStyle('#374151', {
      h1: `font-size:22.4px;text-align:center;margin-bottom:16px;border-bottom:1px solid ${ARTICLE_BLUE};padding-bottom:8px;`,
      h2: `font-size:20px;color:#111827;border-left:4px solid ${ARTICLE_BLUE};padding-left:12px;`,
      h3: 'color:#374151;',
      em: 'color:#4b5563;',
      a: 'border-bottom-style:dashed;',
      blockquote: `margin:20px 0;padding:12px 16px;background-color:#f3f4f6;border-left:3px solid ${ARTICLE_BLUE};color:#4b5563;`,
      hr: 'border-top-color:#e5e7eb;',
      th: `padding:12px 8px;color:#111827;background-color:#ffffff;border-bottom:2px solid ${ARTICLE_BLUE};`,
      td: 'padding:12px 8px;border-bottom-color:#f3f4f6;',
      '.wf-list-bullet': 'border-radius:50%;',
    }),
  },

  'blue-fresh': {
    name: '晴蓝序章',
    englishName: 'Sky Blue Chapters',
    styles: {
      container: 'box-sizing:border-box;max-width:100%;margin:0 auto;padding:8px 16px 24px;background-color:#ffffff;color:#292929;font-family:"PingFang SC",-apple-system,BlinkMacSystemFont,"Microsoft YaHei",sans-serif;font-size:15px;line-height:1.75;letter-spacing:0.5px;overflow-wrap:break-word;',
      h1: 'font-size: 24px; font-weight: 600; color: #2c3e50 !important; line-height: 1.4 !important; margin: 32px 0 16px; padding-bottom: 8px; border-bottom: 2px solid #3B7BF8;',
      h2: 'margin:48px 0 26px;padding:0;font-size:18px;font-weight:700;line-height:1.75;color:#3B7BF8;letter-spacing:0.5px;text-align:center;',
      h3: 'font-size: 20px; font-weight: 600; color: #34495e !important; line-height: 1.4 !important; margin: 24px 0 12px;',
      h4: 'font-size: 18px; font-weight: 600; color: #34495e !important; line-height: 1.4 !important; margin: 20px 0 10px;',
      h5: 'font-size: 17px; font-weight: 600; color: #34495e !important; line-height: 1.4 !important; margin: 18px 0 9px;',
      h6: 'font-size: 16px; font-weight: 600; color: #34495e !important; line-height: 1.4 !important; margin: 16px 0 8px;',
      p: 'margin:0 0 24px;padding:0;line-height:1.75;color:#292929;font-size:15px;text-align:left;clear:both;min-height:1em;',
      strong: 'font-weight: 600; color: #3B7BF8 !important;',
      em: 'font-style: italic; color: #555 !important;',
      a: 'color:#3B7BF8;text-decoration:none;border-bottom:1px solid #3B7BF8;',
      ul: 'margin: 16px 0; padding-left: 24px;',
      ol: 'margin: 16px 0; padding-left: 24px;',
      li: 'margin: 8px 0; line-height: 1.8 !important;',
      blockquote: 'margin: 16px 0; padding: 8px 16px; background-color: #fafafa !important; border-left: 3px solid #999; color: #666 !important; line-height: 1.5 !important;',
      code: 'font-family: Consolas, Monaco, "Courier New", monospace; font-size: 14px; padding: 2px 6px; background-color: #f5f5f5 !important; color: #3B7BF8 !important; border-radius: 3px;',
      pre: AZURE_CODE_STYLE,
      hr: 'margin: 32px 0; border: none; border-top: 1px solid #e0e0e0;',
      img: 'display:inline-block;max-width:100%;height:auto;margin:0;border-radius:0;width:auto;vertical-align:middle;',
      table: 'width: 100%; margin: 20px 0; border-collapse: collapse; font-size: 15px;',
      th: 'background-color: #f0f0f0 !important; padding: 10px; text-align: left; border: 1px solid #e0e0e0; font-weight: 600;',
      td: 'padding: 10px; border: 1px solid #e0e0e0;',
      tr: 'border-bottom: 1px solid #e0e0e0;',
      '.chapter-number': 'display:block;color:inherit;font-family:Georgia,"Times New Roman",serif;font-style:italic;font-size:90px;font-weight:400;letter-spacing:-0.09em;line-height:1;margin-bottom:10px;padding-right:0.09em;',
      'p.image-paragraph': 'text-align:center !important;text-indent:0 !important;',
      '.image-block': 'display:block;margin:24px 0 8px;',
      '.image-caption': 'font-size:12px;color:inherit;',
      ...AZURE_CODE_FRAME,
    }
  },

  'wechat-nyt': {
    name: '黑白报章',
    englishName: 'Monochrome Journal',
    styles: {
      container: 'max-width: 680px; margin: 0 auto; padding: 20px 12px 48px 12px; font-family: Georgia, "Times New Roman", Times, serif; font-size: 18px; line-height: 1.8 !important; color: #121212 !important; background-color: #fff !important; word-wrap: break-word;',
      h1: 'font-size: 42px; font-weight: 700; color: #000 !important; line-height: 1.2 !important; margin: 56px 0 16px; font-family: Georgia, serif; letter-spacing: -0.02em; border-bottom: 1px solid #000; padding-bottom: 16px;',
      h2: 'font-size: 32px; font-weight: 700; color: #000 !important; line-height: 1.3 !important; margin: 48px 0 16px; font-family: Georgia, serif; letter-spacing: -0.01em;',
      h3: 'font-size: 24px; font-weight: 700; color: #121212 !important; line-height: 1.4 !important; margin: 40px 0 16px; font-family: Georgia, serif;',
      h4: 'font-size: 20px; font-weight: 700; color: #1a1a1a !important; line-height: 1.5 !important; margin: 32px 0 12px; font-family: Georgia, serif;',
      h5: 'font-size: 18px; font-weight: 700; color: #2a2a2a !important; line-height: 1.5 !important; margin: 28px 0 12px; font-family: Georgia, serif;',
      h6: 'font-size: 16px; font-weight: 700; color: #3a3a3a !important; line-height: 1.5 !important; margin: 24px 0 10px; font-family: Georgia, serif; font-style: italic;',
      p: 'margin: 20px 0 !important; line-height: 1.8 !important; color: #121212 !important; text-align: left;',
      strong: 'font-weight: 700; color: #000 !important;',
      em: 'font-style: italic; color: #121212 !important;',
      a: 'color: #326891 !important; text-decoration: none; border-bottom: 1px solid #326891; word-break: break-all;',
      ul: 'margin: 24px 0; padding-left: 40px;',
      ol: 'margin: 24px 0; padding-left: 40px;',
      li: 'margin: 12px 0; line-height: 1.8 !important; color: #121212 !important; text-align: left;',
      blockquote: 'margin: 24px 0; padding: 14px 24px; background-color: #f7f7f7 !important; border-left: 5px solid #121212; color: #121212 !important; font-size: 18px; line-height: 1.6 !important; font-style: italic; font-family: Georgia, serif;',
      code: 'font-family: "Courier New", Courier, monospace; font-size: 16px; padding: 2px 6px; background-color: #f0f0f0 !important; color: #666 !important; border: 1px solid #ddd;',
      pre: MONOCHROME_CODE_STYLE,
      hr: 'margin: 48px auto; border: none; height: 1px; background-color: #ddd !important; max-width: 100px;',
      img: 'max-width: 100%; max-height: 600px !important; height: auto; display: block; margin: 32px auto; border: 1px solid #ddd;',
      table: 'width: 100%; margin: 32px 0; border-collapse: collapse; font-size: 16px; border: 1px solid #ddd;',
      th: 'background-color: #f7f7f7 !important; padding: 14px 16px; text-align: left; border: 1px solid #ddd; font-weight: 700; color: #121212 !important; font-family: Georgia, serif;',
      td: 'padding: 14px 16px; border: 1px solid #ddd; color: #121212 !important;',
      tr: 'border-bottom: 1px solid #ddd;',
      ...MONOCHROME_CODE_FRAME,
    }
  },

  'warm-docs': {
    name: '橙光文笺',
    englishName: 'Orange Letters',
    styles: {
      container: 'max-width: 700px; margin: 0 auto; padding: 16px 20px 40px 20px; font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Noto Sans SC", "Helvetica Neue", sans-serif; font-size: 16px; line-height: 1.8 !important; color: #1A1A1A !important; background-color: #FAFAF9 !important; word-wrap: break-word;',
      h1: 'font-size: 28px; font-weight: 700; color: #1A1A1A !important; line-height: 1.3 !important; margin: 36px 0 12px; padding-bottom: 12px; border-bottom: 3px solid #3B7BF8;',
      h2: 'font-size: 22px; font-weight: 700; color: #1A1A1A !important; line-height: 1.35 !important; margin: 36px 0 14px; padding-top: 16px; border-top: 3px solid #3B7BF8;',
      h3: 'font-size: 18px; font-weight: 600; color: #1A1A1A !important; line-height: 1.4 !important; margin: 28px 0 12px; padding-left: 14px; border-left: 4px solid #3B7BF8;',
      h4: 'font-size: 16px; font-weight: 600; color: #3B7BF8 !important; line-height: 1.45 !important; margin: 24px 0 10px;',
      h5: 'font-size: 15px; font-weight: 600; color: #6B6B6B !important; line-height: 1.5 !important; margin: 20px 0 8px;',
      h6: 'font-size: 14px; font-weight: 600; color: #6B6B6B !important; line-height: 1.5 !important; margin: 18px 0 8px;',
      p: 'margin: 18px 0 !important; line-height: 1.8 !important; color: #1A1A1A !important;',
      strong: 'font-weight: 600; color: #3B7BF8 !important;',
      em: 'font-style: italic; color: #6B6B6B !important;',
      a: 'color: #3B7BF8 !important; text-decoration: none; border-bottom: 1px solid #3B7BF8;',
      ul: 'margin: 18px 0; padding-left: 28px;',
      ol: 'margin: 18px 0; padding-left: 28px;',
      li: 'margin: 8px 0; line-height: 1.8 !important; color: #1A1A1A !important;',
      blockquote: 'margin: 20px 0; padding: 12px 18px; background-color: #f1f6ff !important; border-left: 4px solid #3B7BF8; color: #1A1A1A !important; font-size: 15px; line-height: 1.7 !important; border-radius: 0 4px 4px 0;',
      code: 'font-family: "JetBrains Mono", "SF Mono", Consolas, monospace; font-size: 14px; padding: 2px 6px; background-color: #f1f5f9 !important; color: #3B7BF8 !important; border-radius: 3px; border: 1px solid #E5E5E5;',
      pre: AZURE_CODE_STYLE,
      hr: 'margin: 32px 0; border: none; border-top: 1px solid #E5E5E5;',
      img: 'max-width: 100%; max-height: 500px !important; height: auto; display: block; margin: 22px auto; border-radius: 4px;',
      table: 'width: 100%; margin: 22px 0; border-collapse: collapse; font-size: 15px;',
      th: 'background-color: #edf4ff !important; padding: 10px 14px; text-align: left; border: 1px solid #E5E5E5; font-weight: 600; color: #1A1A1A !important;',
      td: 'padding: 10px 14px; border: 1px solid #E5E5E5; color: #1A1A1A !important;',
      tr: 'border-bottom: 1px solid #E5E5E5;',
      ...AZURE_CODE_FRAME,
    }
  },
};
