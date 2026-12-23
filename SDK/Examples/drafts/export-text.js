// Call this function from a click handler. Only the system panel selects the destination.
async function exportText(name, text) {
  const {transfer, files} = window.toolbox;
  const bytes = new TextEncoder().encode(text);
  const id = await transfer.begin(bytes.length);
  try {
    for (let offset = 0; offset < bytes.length; offset += 24576) {
      const chunk = bytes.subarray(offset, offset + 24576);
      await transfer.append({id, offset, data: btoa(String.fromCharCode(...chunk))});
    }
    return await files.saveExport(name, id);
  } catch (error) {
    await transfer.discard(id).catch(() => {});
    throw error;
  }
}
