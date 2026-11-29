/* Runs image export away from the UI thread. Imported by a local blob worker. */
self.window = self;
self.document = {createElement(name) {
  if (name !== 'canvas') throw Error('invalid_element');
  const c = new OffscreenCanvas(1, 1);
  c.toBlob = (callback, type, quality) => c.convertToBlob({type, quality}).then(callback, () => callback(null));
  return c;
}};
self.onmessage = async ({data}) => {
  const images = [];
  try {
    const {tool, files, settings, watermark} = data;
    images.push(...data.images);
    if (watermark) settings.waterImage = watermark;
    const items = images.map((image, index) => ({image, file: files[index]}));
    const c = ['stitch', 'collage'].includes(tool) ? ImageEngine.combine(items, tool, settings) : ImageEngine.renderSingle(images[0], tool, settings);
    const canvases = tool === 'grid' ? ImageEngine.split(c) : [c];
    const results = [];
    for (const source of canvases) {
      const format = ['compress','convert','stitch','collage'].includes(tool) ? settings.format : (files[0].type === 'image/png' ? 'png' : files[0].type === 'image/webp' ? 'webp' : 'jpg');
      let output = source;
      if (format === 'jpg') {
        output = ImageEngine.canvas(source.width, source.height);
        const ctx = output.getContext('2d'); ctx.fillStyle = settings.background === 'transparent' ? '#ffffff' : settings.background;
        ctx.fillRect(0,0,source.width,source.height); ctx.drawImage(source,0,0);
      }
      let result = tool === 'compress' && settings.mode === 'target' && format !== 'png' ? await ImageEngine.targetEncode(output, format, settings.target) : {blob: await ImageEngine.encode(output, format, settings.quality/100), unmet: false};
      let originalCopy = false;
      if (tool === 'compress' && settings.keepSmaller && format === 'png' && files[0].type === 'image/png' && result.blob.size > files[0].size) { result.blob = files[0]; originalCopy = true; }
      if (tool === 'compress' && settings.mode === 'target' && result.blob.size > settings.target*1024) result.unmet = true;
      results.push({blob:result.blob, unmet:result.unmet, originalCopy, format, width:output.width, height:output.height});
    }
    self.postMessage({results});
  } catch (error) { self.postMessage({error:error.message || 'processing_failed'}); }
  finally { images.forEach(image => image.close()); if (data.settings.waterImage) data.settings.waterImage.close(); }
};
