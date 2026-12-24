/**
 * DIMSUMTOWN Android API bridge.
 * Add this file to the SAME Apps Script project as Code.gs.
 * Configure Script Property ANDROID_API_TOKEN before deployment.
 * Existing HTML web app functions and database schema are not replaced.
 */
function doPost(e) {
  try {
    var body = JSON.parse(e && e.postData && e.postData.contents || "{}");
    var expected = PropertiesService.getScriptProperties().getProperty("ANDROID_API_TOKEN") || "";
    var supplied = String(body.token || "");
    if (!expected || !constantTimeTokenMatch_(supplied, expected)) {
      return androidJson_({ok:false, error:"Akses API ditolak."});
    }

    var action = String(body.action || "");
    var payload = body.payload && typeof body.payload === "object" ? body.payload : {};
    var result;

    switch (action) {
      case "getCashierMasterData":
        result = getCashierMasterData();
        break;
      case "ownerLogin":
        result = verifyOwnerPin(String(payload.pin || ""));
        break;
      case "getOwnerData":
        result = getAppData(String(payload.ownerToken || ""));
        break;
      case "ownerSaveMenu":
        result = saveMenuItem(payload, String(payload.ownerToken || ""));
        break;
      case "ownerSavePromo":
        result = savePromo(payload, String(payload.ownerToken || ""));
        break;
      case "ownerGetPromoData":
        result = getPromoManagementData(String(payload.ownerToken || ""));
        break;
      case "ownerSetPromoStatus":
        result = setPromoStatus(String(payload.id || ""), String(payload.status || ""), String(payload.ownerToken || ""));
        break;
      case "ownerUpdatePromo":
        result = updatePromo(payload, String(payload.ownerToken || ""));
        break;
      case "ownerGetPromoRights":
        result = ownerGetPromoRights(String(payload.ownerToken || ""));
        break;
      case "findSurpriseRights":
        result = {rights: findSurpriseRights(String(payload.phone || ""))};
        break;
      case "ownerKeepPromo":
        result = ownerKeepPromo(String(payload.ownerToken || ""), payload);
        break;
      case "findAllPromoRights":
        result = {rights: findAllPromoRights(String(payload.phone || ""))};
        break;
      case "schedulePromoPickup":
        result = schedulePromoPickup(payload);
        break;
      case "findPromoRights":
        result = {rights: findPromoRights(String(payload.phone || ""))};
        break;
      case "claimPromoRights":
        result = claimPromoRights(payload);
        break;
      case "ownerCreateOnlineOrder":
        result = ownerCreateOnlineOrder(String(payload.ownerToken || ""), payload);
        break;
      case "ownerUpdateOrderStatus":
        result = ownerUpdateOrderStatus(String(payload.ownerToken || ""), String(payload.id || ""), String(payload.status || ""));
        break;
      case "ownerGetReport":
        result = getOwnerReport(String(payload.ownerToken || ""), String(payload.start || ""), String(payload.end || ""));
        break;
      case "ownerSaveSettings":
        result = saveOwnerSettings(payload, String(payload.ownerToken || ""));
        break;
      case "getCashierOrders":
        result = getCashierOrders();
        break;
      case "getOrderDetails":
        result = getOrderDetails(String(payload.id || ""));
        break;
      case "saveCashierOrder":
        result = saveCashierOrderIdempotent(payload);
        break;
      case "getCashierMasterData":
        result = getCashierMasterData();
        break;
      case "scheduleSurprisePickup":
        result = scheduleSurprisePickup(payload);
        break;
      case "updateOrderStatus":
        result = updateOrderStatus(String(payload.id || ""), String(payload.status || ""));
        break;
      default:
        throw new Error("Aksi API tidak dikenal.");
    }
    return androidJson_({ok:true, data:result});
  } catch (err) {
    return androidJson_({ok:false, error:String(err && err.message || err)});
  }
}

function androidJson_(value) {
  return ContentService.createTextOutput(JSON.stringify(value))
    .setMimeType(ContentService.MimeType.JSON);
}

function constantTimeTokenMatch_(a, b) {
  a = String(a || "");
  b = String(b || "");
  if (!a || !b || a.length !== b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}
