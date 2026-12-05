'use strict';

async function saveTextExport(name, text) {
  const bytes = new TextEncoder().encode(text);
  const transfer = await toolbox.transfer.begin(bytes.length);
  try {
    for (let offset = 0; offset < bytes.length; offset += 24576) {
      const chunk = bytes.subarray(offset,offset+24576);
      await toolbox.transfer.append({id:transfer,offset,data:btoa(String.fromCharCode(...chunk))});
    }
    if (toolbox.files.saveExport) return await toolbox.files.saveExport(name,transfer);
    // Earlier compatible hosts expose a directory picker with collision-safe filenames.
    await toolbox.files.chooseExportDirectory();
    try { return await toolbox.files.writeExport(name,transfer); }
    finally { await toolbox.files.finishExport(); }
  } finally { await toolbox.transfer.discard(transfer); }
}
