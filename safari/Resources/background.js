// Context menu items on selected text. Each click asks the page for the sentence around the
// selection, sends one message to the Mac side (SafariWebExtensionHandler.swift) and lets the
// page show the result.

const APP_ID = "app.lexivoice.LexiVoice";
const MENUS = [
  { id: "lexivoice-save", action: "save", message: "menu_save" },
  { id: "lexivoice-speak", action: "speak", message: "menu_speak" },
  { id: "lexivoice-define", action: "define", message: "menu_define" },
];

// The background page is not persistent, so the menus are rebuilt every time it loads.
// "Save" needs the Pickle app; without it the item is left out.
async function createMenus() {
  await browser.contextMenus.removeAll();
  const status = await sendToApp({ action: "status" });
  for (const menu of MENUS) {
    if (menu.action === "save" && status.canSave === false) continue;
    browser.contextMenus.create({
      id: menu.id,
      title: browser.i18n.getMessage(menu.message),
      contexts: ["selection"],
    });
  }
}
createMenus();
browser.runtime.onInstalled.addListener(createMenus);

async function sendToApp(message) {
  try {
    return (await browser.runtime.sendNativeMessage(APP_ID, message)) ?? { ok: false, error: "응답이 없어요." };
  } catch (error) {
    return { ok: false, error: `LexiVoice에 연결하지 못했어요. (${error?.message ?? error})` };
  }
}

async function run(action, word, tab, frameId) {
  const target = frameId == null ? {} : { frameId };
  let context = {};
  try {
    context = (await browser.tabs.sendMessage(tab.id, { type: "lexivoice-context", word }, target)) ?? {};
  } catch {
    // No content script on this page (for example a Safari settings page): save the word alone.
  }
  const reply = await sendToApp({
    action,
    word,
    sentence: context.sentence ?? "",
    url: tab.url ?? "",
    title: tab.title ?? "",
  });
  try {
    await browser.tabs.sendMessage(tab.id, { type: "lexivoice-result", action, word, reply }, target);
  } catch {}
  return reply;
}

browser.contextMenus.onClicked.addListener((info, tab) => {
  const menu = MENUS.find((m) => m.id === info.menuItemId);
  const word = (info.selectionText ?? "").trim();
  if (!menu || !word || !tab) return;
  run(menu.action, word, tab, info.frameId);
});

// Buttons inside the dictionary card ("Pickle에 저장", "듣기").
browser.runtime.onMessage.addListener((message, sender) => {
  if (message?.type !== "lexivoice-run" || !sender.tab) return;
  return run(message.action, message.word, sender.tab, sender.frameId);
});
