function normalizePhoneForStorage_(value) {
  const digits = String(value || "").replace(/\D/g, "");
  if (digits.startsWith("62")) return "0" + digits.slice(2);
  if (digits.startsWith("8")) return "0" + digits;
  return digits;
}
function normalizePhoneKey_(value) {
  let digits = String(value || "").replace(/\D/g, "");
  if (digits.startsWith("0")) digits = "62" + digits.slice(1);
  else if (digits.startsWith("8")) digits = "62" + digits;
  return digits;
}

const SPREADSHEET_ID = "1Pmiquz5l3hipxgM-MoqAfEixCA7nNSQFLzqO-WQBOTs";
const TZ = "Asia/Jakarta";

const SHEETS = {
  MENU: ["SKU","NAMA","HARGA","KATEGORI","STATUS"],
  TRANSAKSI: ["ID_TRANSAKSI","WAKTU","JENIS","PLATFORM","KODE_PESANAN","NAMA_PELANGGAN","NO_TELEPON","ALAMAT","SUBTOTAL","DISKON","TOTAL","METODE_BAYAR","STATUS_BAYAR","STATUS_PESANAN","CATATAN","DIBUAT_OLEH","TANGGAL_AMBIL","WAKTU_AMBIL","MODE_PENGERJAAN","UANG_DITERIMA","KEMBALIAN","BUKTI_BAYAR","WAKTU_MULAI_PROSES","WAKTU_SIAP_DIAMBIL","WAKTU_SELESAI","KODE_PROMO","NAMA_PROMO"],
  DETAIL_TRANSAKSI: ["ID_DETAIL","ID_TRANSAKSI","SKU","NAMA_PRODUK","HARGA","QTY","CATATAN","TOTAL_BARIS"],
  PEMBAYARAN: ["ID_PEMBAYARAN","ID_TRANSAKSI","WAKTU","METODE","NOMINAL","STATUS","UANG_DITERIMA","KEMBALIAN","BUKTI_BAYAR"],
  PENGATURAN: ["KUNCI","NILAI"],
  KARYAWAN: ["ID_USER","NAMA","EMAIL","PIN_HASH","ROLE","STATUS"],
  LOG_AKTIVITAS: ["WAKTU","AKTIVITAS","ID_REFERENSI","KETERANGAN","PELAKU"],
  PROMO: ["ID_PROMO","NAMA_PROMO","JENIS_PROMO","HARGA_PAKET","TANGGAL_MULAI","TANGGAL_SELESAI","STATUS","KETERANGAN","DIBUAT_PADA","KODE_PROMO"],
  DETAIL_PROMO: ["ID_DETAIL_PROMO","ID_PROMO","SKU","NAMA_MENU","QTY","HARGA_NORMAL","JENIS_PENAWARAN","HARGA_PROMO","PERAN"] ,
  HAK_SURPRISE: ["ID_HAK","ID_PEMBELIAN","ID_PROMO","NAMA_PROMO","NAMA_PELANGGAN","NO_TELEPON","SKU","NAMA_MENU","QTY_AWAL","QTY_TERPAKAI","SISA_HAK","STATUS","DIBUAT_PADA"],
  HAK_PROMO: ["ID_HAK","ID_PEMBELIAN","ID_PROMO","KODE_PROMO","NAMA_PROMO","NAMA_PELANGGAN","NO_TELEPON","SKU","NAMA_MENU","HARGA_SATUAN","QTY_AWAL","QTY_TERPAKAI","SISA_HAK","STATUS","DIBUAT_PADA","ID_PENGAMBILAN"],
  RIWAYAT_PENGAMBILAN: ["ID_PENGAMBILAN","ID_HAK","NO_TELEPON","NAMA_PELANGGAN","SKU","NAMA_MENU","QTY_DIMINTA","TANGGAL_AMBIL","WAKTU_AMBIL","STATUS","DIKONFIRMASI_OLEH","DIBUAT_PADA","WAKTU_SELESAI","CATATAN"]
};

function doGet(e) {
  const requested = e && e.parameter ? String(e.parameter.page || "owner") : "owner";
  const page = ["owner","order","kasir"].includes(requested) ? requested : "owner";
  const file = page === "owner" ? "Owner" : page === "kasir" ? "Kasir" : "Index";
  const t = HtmlService.createTemplateFromFile(file);
  t.startPage = page;
  // Terima kedua nama parameter agar link lama page=order&model=offline tetap terbaca.
  const requestedMode = e && e.parameter
    ? String(e.parameter.mode || e.parameter.model || "online").toLowerCase()
    : "online";
  t.orderMode = requestedMode === "offline" ? "OFFLINE" : "ONLINE";
  return t.evaluate()
    .setTitle("DIMSUMTOWN POS")
    .addMetaTag("viewport", "width=device-width, initial-scale=1")
    .setXFrameOptionsMode(HtmlService.XFrameOptionsMode.ALLOWALL);
}


/* ===== OWNER PIN SECURITY ===== */
function initializeOwnerPin() {
  const props=PropertiesService.getScriptProperties();
  const pin=String(props.getProperty("OWNER_PIN_SETUP")||"").trim();
  if(!/^\d{6,12}$/.test(pin)) throw new Error("Isi OWNER_PIN_SETUP dengan PIN 6-12 digit terlebih dahulu.");
  const salt=Utilities.getUuid()+Utilities.getUuid();
  const hash=Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256,salt+"|"+pin,Utilities.Charset.UTF_8)
    .map(b=>(b<0?b+256:b).toString(16).padStart(2,"0")).join("");
  props.setProperty("OWNER_PIN_SALT",salt);
  props.setProperty("OWNER_PIN_HASH",hash);
  props.deleteProperty("OWNER_PIN_SETUP");
  return "PIN Owner berhasil diaktifkan. Hapus nilai OWNER_PIN_SETUP jika masih tersimpan.";
}
function verifyOwnerPin(pin) {
  const props=PropertiesService.getScriptProperties();
  const salt=props.getProperty("OWNER_PIN_SALT"), expected=props.getProperty("OWNER_PIN_HASH");
  if(!salt||!expected) throw new Error("PIN Owner belum dikonfigurasi di Script Properties.");
  const input=String(pin||"").trim();
  if(!/^\d{6,12}$/.test(input)) throw new Error("PIN harus 6-12 digit.");
  const actual=Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256,salt+"|"+input,Utilities.Charset.UTF_8)
    .map(b=>(b<0?b+256:b).toString(16).padStart(2,"0")).join("");
  if(actual!==expected) throw new Error("PIN Owner salah.");
  const token=Utilities.getUuid()+Utilities.getUuid();
  CacheService.getScriptCache().put("OWNER_SESSION_"+token,"1",21600);
  return {ok:true,token:token};
}
function assertOwnerSession_(token) {
  if(!token || CacheService.getScriptCache().get("OWNER_SESSION_"+String(token))!=="1")
    throw new Error("Sesi Owner berakhir. Silakan masukkan PIN kembali.");
}
function ownerCreateOnlineOrder(token, payload) {
  assertOwnerSession_(token);
  payload = Object.assign({}, payload || {});
  payload.type = "ONLINE";
  payload.platform = "OWNER MANUAL";
  payload.createdBy = "OWNER";
  payload.customerPhone = normalizePhoneForStorage_(payload.customerPhone);
  if (!payload.method) payload.method = "Tunai";
  if (!payload.pickupMode) payload.pickupMode = "QUEUE";
  return saveOrder(payload);
}
function ownerUpdateOrderStatus(token,id,status) {
  assertOwnerSession_(token); return updateOrderStatus(id,status);
}
function ownerReleaseScheduledOrder(token,id) {
  assertOwnerSession_(token); return releaseScheduledOrder(id,token);
}
function ownerUpdatePayment(token,id,status,amountReceived,proof) {
  assertOwnerSession_(token); return updatePayment(id,status,amountReceived,proof,token);
}
/* ===== END OWNER PIN SECURITY ===== */

function getDb_() {
  return SpreadsheetApp.openById(SPREADSHEET_ID);
}

function setupDatabase() {
  const ss = getDb_();
  Object.keys(SHEETS).forEach(name => {
    let sh = ss.getSheetByName(name);
    if (!sh) sh = ss.insertSheet(name);
    const required = SHEETS[name];
    const lastCol = Math.max(sh.getLastColumn(), 1);
    const current = sh.getRange(1, 1, 1, lastCol).getValues()[0].map(String);
    const existing = current.filter(Boolean);
    if (!existing.length) {
      sh.getRange(1, 1, 1, required.length).setValues([required]);
      sh.setFrozenRows(1);
      sh.getRange(1,1,1,required.length).setFontWeight("bold").setBackground("#263238").setFontColor("#ffffff");
    } else {
      const missing = required.filter(h => existing.indexOf(h) === -1);
      if (missing.length) sh.getRange(1, lastCol + 1, 1, missing.length).setValues([missing]);
    }
  });
  const settings = ss.getSheetByName("PENGATURAN");
  const existingKeys = settings.getLastRow() > 1 ? settings.getRange(2,1,settings.getLastRow()-1,1).getValues().flat() : [];
  [["KAPASITAS_SLOT","5"],["DURASI_SLOT_MENIT","30"],["NAMA_OUTLET","DIMSUMTOWN"],["MATA_UANG","IDR"],["ALARM_BARU_MENIT","10"],["ALARM_DIPROSES_MENIT","30"],["ALARM_SIAP_DIAMBIL_MENIT","15"],["DAFTAR_PETUGAS","Owner"]].forEach(row => {
    if (existingKeys.indexOf(row[0]) === -1) settings.appendRow(row);
  });
  // Set phone columns to plain text before future writes, preserving leading zeroes.
  ["TRANSAKSI","HAK_SURPRISE","HAK_PROMO","RIWAYAT_PENGAMBILAN"].forEach(name => {
    const sh=ss.getSheetByName(name);
    if(sh){
      const headers=sh.getRange(1,1,1,sh.getLastColumn()).getValues()[0].map(String);
      const col=headers.indexOf("NO_TELEPON")+1;
      if(col) sh.getRange(1,col,sh.getMaxRows(),1).setNumberFormat("@");
    }
  });
  repairPhoneNumberColumns_();
  installRegularMenuDIMSUMTOWN_();
  clearCashierMasterCache_();
  return "Database siap. Header lama dipertahankan dan kolom yang kurang ditambahkan.";
}

function installRegularMenuDIMSUMTOWN_() {
  const sh=getDb_().getSheetByName("MENU");
  const items=[
    ["DT-MEN-06","Dimsum Mentai (isi 6)",30000,"Dimsum","AKTIF"],
    ["DT-MEN-08","Dimsum Mentai (isi 8)",40000,"Dimsum","AKTIF"],
    ["DT-MEN-10","Dimsum Mentai (isi 10)",50000,"Dimsum","AKTIF"],
    ["DT-LAV-06","Dimsum Lava (isi 6)",30000,"Dimsum","AKTIF"],
    ["DT-LAV-08","Dimsum Lava (isi 8)",40000,"Dimsum","AKTIF"],
    ["DT-LAV-10","Dimsum Lava (isi 10)",50000,"Dimsum","AKTIF"],
    ["DT-CHM-06","Dimsum Chesemelt (isi 6)",30000,"Dimsum","AKTIF"],
    ["DT-CHM-08","Dimsum Chesemelt (isi 8)",40000,"Dimsum","AKTIF"],
    ["DT-CHM-10","Dimsum Chesemelt (isi 10)",50000,"Dimsum","AKTIF"],
    ["DT-MIX-06","Dimsum Mix Special (isi 6)",30000,"Dimsum","AKTIF"],
    ["DT-MIX-08","Dimsum Mix Special (isi 8)",40000,"Dimsum","AKTIF"],
    ["DT-MIX-10","Dimsum Mix Special (isi 10)",50000,"Dimsum","AKTIF"],
    ["DT-TCH-06","Dimsum Topchese (isi 6)",42000,"Dimsum","AKTIF"],
    ["DT-TCH-08","Dimsum Topchese (isi 8)",56000,"Dimsum","AKTIF"],
    ["DT-TCH-10","Dimsum Topchese (isi 10)",70000,"Dimsum","AKTIF"],
    ["DT-BOL-06","Dimsum Bolognese (isi 6)",42000,"Dimsum","AKTIF"],
    ["DT-BOL-08","Dimsum Bolognese (isi 8)",56000,"Dimsum","AKTIF"],
    ["DT-BOL-10","Dimsum Bolognese (isi 10)",70000,"Dimsum","AKTIF"],
    ["DT-BRU-06","Dimsum Brulee (isi 6)",40000,"Dimsum","AKTIF"],
    ["DT-BRU-08","Dimsum Brulee (isi 8)",50000,"Dimsum","AKTIF"],
    ["DT-BRU-10","Dimsum Brulee (isi 10)",60000,"Dimsum","AKTIF"],
    ["DT-ORI-06","Dimsum Ori (isi 6)",25000,"Dimsum","AKTIF"],
    ["DT-ORI-10","Dimsum Ori (isi 10)",35000,"Dimsum","AKTIF"],
    ["DT-PPL-MIX","Dimsum Party Platter - Mix Special Party (isi 17)",80000,"Party Platter","AKTIF"],
    ["DT-PPL-BOL","Dimsum Party Platter - Full Bolognese (isi 17)",150000,"Party Platter","AKTIF"],
    ["DT-WON-KER","Wonton Kering",15000,"Wonton","AKTIF"],
    ["DT-WON-KUA","Wonton Kuah",18000,"Wonton","AKTIF"],
    ["DT-WON-GOR","Wonton Goreng",20000,"Wonton","AKTIF"],
    ["DT-WON-MEN","Wonton Mentai",20000,"Wonton","AKTIF"],
    ["DT-PGK-TAI","Pangsit Keju Kuah Taichan",25000,"Pangsit","AKTIF"]
  ];
  const headers=sh.getRange(1,1,1,sh.getLastColumn()).getValues()[0].map(String);
  const col=k=>headers.indexOf(k)+1;
  const skuCol=col("SKU"),nameCol=col("NAMA"),priceCol=col("HARGA"),catCol=col("KATEGORI"),statusCol=col("STATUS");
  if([skuCol,nameCol,priceCol,catCol,statusCol].some(x=>x<1)) throw new Error("Kolom MENU belum lengkap. Jalankan setupDatabase() terlebih dahulu.");
  const last=sh.getLastRow(), rows=last>1?sh.getRange(2,1,last-1,sh.getLastColumn()).getValues():[];
  const rowBySku={};
  rows.forEach((r,i)=>{const sku=String(r[skuCol-1]||"").trim();if(sku)rowBySku[sku]=i+2;});
  const samples={"DSM001":"Dimsum Original","DSM002":"Dimsum Mentai","DSM003":"Dimsum Keju","DSM004":"Dimsum Mozarella","DSM005":"Dimsum Mix","DSM006":"Es Teh","DSM007":"Lemon Tea"};
  Object.keys(samples).forEach(sku=>{const row=rowBySku[sku];if(row&&String(sh.getRange(row,nameCol).getValue())===samples[sku])sh.getRange(row,statusCol).setValue("NONAKTIF");});
  const add=[];
  items.forEach(item=>{
    const row=rowBySku[item[0]];
    if(row){sh.getRange(row,nameCol).setValue(item[1]);sh.getRange(row,priceCol).setValue(item[2]);sh.getRange(row,catCol).setValue(item[3]);sh.getRange(row,statusCol).setValue(item[4]);}
    else add.push(item);
  });
  if(add.length)sh.getRange(sh.getLastRow()+1,1,add.length,5).setValues(add);
  return {added:add.length,total:items.length};
}
function installRegularMenuDIMSUMTOWN(){
  const result=installRegularMenuDIMSUMTOWN_();clearCashierMasterCache_();
  return "Master menu reguler DIMSUMTOWN siap. Total "+result.total+" variasi; "+result.added+" menu baru ditambahkan.";
}

function promoIsCurrentlyValid_(p, today) {
  if (String(p.STATUS || "").toUpperCase() !== "AKTIF") return false;
  const start = String(p.TANGGAL_MULAI || "").slice(0,10);
  const end = String(p.TANGGAL_SELESAI || "").slice(0,10);
  return (!start || start <= today) && (!end || end >= today);
}

function getPromoManagementData(ownerToken) {
  assertOwnerSession_(ownerToken);
  const ss=getDb_();
  const details=readObjects_(ss.getSheetByName("DETAIL_PROMO"));
  const promos=readObjects_(ss.getSheetByName("PROMO")).map(p=>Object.assign({},p,{items:details.filter(d=>String(d.ID_PROMO)===String(p.ID_PROMO))}));
  return {menu:readObjects_(ss.getSheetByName("MENU")).filter(x=>String(x.STATUS).toUpperCase()==="AKTIF"),promos:promos};
}

function savePromo(payload,ownerToken) {
  assertOwnerSession_(ownerToken);
  if(!payload) throw new Error("Data promo tidak ditemukan.");
  const name=String(payload.name||"").trim();
  const code=String(payload.code||"").trim().toUpperCase().replace(/\s+/g,"");
  const type=String(payload.type||"LANGSUNG").toUpperCase();
  const price=Number(payload.packagePrice||0);
  const items=Array.isArray(payload.items)?payload.items:[];
  const startDate=String(payload.start||"").trim(), endDate=String(payload.end||"").trim();
  if(!name) throw new Error("Nama promo wajib diisi.");
  if(!code || !/^[A-Z0-9_-]{3,24}$/.test(code)) throw new Error("Kode promo wajib 3-24 karakter (huruf, angka, - atau _).");
  if(!["LANGSUNG","SURPRISE"].includes(type)) throw new Error("Jenis promo tidak valid.");
  if(!items.length) throw new Error("Tambahkan minimal satu menu ke promo.");
  if(startDate && endDate && startDate>endDate) throw new Error("Tanggal akhir tidak boleh sebelum tanggal mulai.");
  if(type==="SURPRISE" && (!Number.isFinite(price)||price<=0)) throw new Error("Harga paket Surprise wajib lebih dari nol.");
  const ss=getDb_(), promoSh=ss.getSheetByName("PROMO");
  const existing=readObjects_(promoSh);
  if(existing.some(p=>String(p.KODE_PROMO||"").toUpperCase()===code)) throw new Error("Kode promo sudah digunakan. Buat kode yang berbeda.");
  const menu=readObjects_(ss.getSheetByName("MENU"));
  const clean=items.map(it=>{
    const m=menu.find(x=>String(x.SKU)===String(it.sku)&&String(x.STATUS).toUpperCase()==="AKTIF");
    const qty=Math.floor(Number(it.qty));
    if(!m||!Number.isFinite(qty)||qty<1) throw new Error("Menu promo tidak valid atau jumlah porsi belum benar.");
    const role=type==="SURPRISE"?"HAK":String(it.role||"BELI").toUpperCase();
    const offer=String(it.offer||"HARGA_NORMAL").toUpperCase();
    if(type==="LANGSUNG" && !["BELI","BONUS"].includes(role)) throw new Error("Jenis item promo tidak valid.");
    if(type==="LANGSUNG" && role==="BONUS") return {sku:m.SKU,name:m.NAMA,qty,normal:Number(m.HARGA)||0,offer:"GRATIS",price:0,role};
    const promoPrice=offer==="HARGA_NORMAL"?(Number(m.HARGA)||0):Number(it.promoPrice);
    if(type==="LANGSUNG" && (!Number.isFinite(promoPrice)||promoPrice<0)) throw new Error("Harga promo menu tidak valid.");
    return {sku:m.SKU,name:m.NAMA,qty,normal:Number(m.HARGA)||0,offer:type==="SURPRISE"?"PAKET":offer,price:promoPrice,role};
  });
  if(type==="LANGSUNG" && !clean.some(x=>x.role==="BELI")) throw new Error("Promo langsung harus memiliki minimal satu menu yang dibeli.");
  const id="PRM-"+Utilities.getUuid().replace(/-/g,"").slice(0,8).toUpperCase();
  appendObject_("PROMO",{ID_PROMO:id,NAMA_PROMO:name,JENIS_PROMO:type,HARGA_PAKET:type==="SURPRISE"?price:"",TANGGAL_MULAI:startDate,TANGGAL_SELESAI:endDate,STATUS:"AKTIF",KETERANGAN:String(payload.note||""),DIBUAT_PADA:new Date(),KODE_PROMO:code});
  const rows=clean.map((x,i)=>({ID_DETAIL_PROMO:id+"-"+(i+1),ID_PROMO:id,SKU:x.sku,NAMA_MENU:x.name,QTY:x.qty,HARGA_NORMAL:x.normal,JENIS_PENAWARAN:x.offer,HARGA_PROMO:x.price,PERAN:x.role}));
  appendObjectsBatch_("DETAIL_PROMO",rows);
  clearCashierMasterCache_();
  log_("PROMO DIBUAT",id,code+" · "+name+" · "+type);
  return {ok:true,id:id,code:code};
}

function getActiveCashierPromos_() {
  const today=Utilities.formatDate(new Date(),TZ,"yyyy-MM-dd");
  const details=readObjects_(getDb_().getSheetByName("DETAIL_PROMO"));
  return readObjects_(getDb_().getSheetByName("PROMO"))
    .filter(p=>["LANGSUNG","SURPRISE"].includes(String(p.JENIS_PROMO).toUpperCase()) && promoIsCurrentlyValid_(p,today))
    .map(p=>Object.assign({},p,{items:details.filter(d=>String(d.ID_PROMO)===String(p.ID_PROMO))}));
}

function updatePromo(payload,ownerToken) {
  assertOwnerSession_(ownerToken);
  payload=payload||{};
  const id=String(payload.id||"").trim();
  const name=String(payload.name||"").trim().toUpperCase();
  const code=String(payload.code||"").trim().toUpperCase().replace(/\s+/g,"");
  const start=String(payload.start||"").trim();
  const end=String(payload.end||"").trim();
  const note=String(payload.note||"").trim().toUpperCase();
  if(!id||!name) throw new Error("ID dan nama promo wajib diisi.");
  if(!/^[A-Z0-9_-]{3,24}$/.test(code)) throw new Error("Kode promo wajib 3-24 karakter (huruf, angka, - atau _).");
  if(start&&end&&start>end) throw new Error("Tanggal akhir tidak boleh sebelum tanggal mulai.");
  const sh=getDb_().getSheetByName("PROMO");
  const row=findRow_(sh,"ID_PROMO",id);
  if(!row) throw new Error("Promo tidak ditemukan.");
  const rows=readObjects_(sh);
  if(rows.some(p=>String(p.ID_PROMO)!==id&&String(p.KODE_PROMO||"").toUpperCase()===code)) throw new Error("Kode promo sudah digunakan promo lain.");
  const type=String(getCellByHeader_(sh,row,"JENIS_PROMO")||"").toUpperCase();
  const price=Number(payload.packagePrice||0);
  if(type==="SURPRISE"&&(!Number.isFinite(price)||price<=0)) throw new Error("Harga paket Surprise wajib lebih dari nol.");
  setCellByHeader_(sh,row,"NAMA_PROMO",name);
  setCellByHeader_(sh,row,"KODE_PROMO",code);
  setCellByHeader_(sh,row,"TANGGAL_MULAI",start);
  setCellByHeader_(sh,row,"TANGGAL_SELESAI",end);
  setCellByHeader_(sh,row,"KETERANGAN",note);
  if(type==="SURPRISE") setCellByHeader_(sh,row,"HARGA_PAKET",price);
  clearCashierMasterCache_();
  log_("PROMO DIPERBARUI",id,code+" · "+name);
  return true;
}

function setPromoStatus(id,status,ownerToken) {
  assertOwnerSession_(ownerToken);
  status=String(status||"").toUpperCase();
  if(!["AKTIF","NONAKTIF"].includes(status)) throw new Error("Status promo tidak valid.");
  const sh=getDb_().getSheetByName("PROMO"),row=findRow_(sh,"ID_PROMO",id);
  if(!row) throw new Error("Promo tidak ditemukan.");
  setCellByHeader_(sh,row,"STATUS",status);
  log_("STATUS PROMO",id,status);
  return true;
}

function getCashierMasterData() {
  const cache = CacheService.getScriptCache();
  const key = "DIMSUMTOWN_CASHIER_MASTER_FAST_V4";
  const cached = cache.get(key);
  if (cached) {
    try { return JSON.parse(cached); } catch (e) {}
  }
  const ss = getDb_();
  const menuSheet = ss.getSheetByName("MENU");
  const menuRows = menuSheet && menuSheet.getLastRow() > 1
    ? menuSheet.getRange(1,1,menuSheet.getLastRow(),menuSheet.getLastColumn()).getValues()
    : [];
  const headers = (menuRows.shift() || []).map(String);
  const menu = menuRows.filter(r => r.some(v => v !== "")).map(r => {
    const o = {}; headers.forEach((h,i) => o[h] = serialize_(r[i])); return o;
  }).filter(x => String(x.STATUS).trim().toUpperCase() === "AKTIF");
  const settingSheet = ss.getSheetByName("PENGATURAN");
  const settingRows = settingSheet && settingSheet.getLastRow() > 1
    ? settingSheet.getRange(2,1,settingSheet.getLastRow()-1,2).getValues() : [];
  const settings = {};
  settingRows.forEach(r => settings[String(r[0])] = r[1]);
  const staff = settings.DAFTAR_PETUGAS
    ? String(settings.DAFTAR_PETUGAS).split("|").map(x=>x.trim()).filter(Boolean)
    : ["Owner"];
  const config = {
    capacity:Number(settings.KAPASITAS_SLOT||5),
    slotMinutes:Number(settings.DURASI_SLOT_MENIT||30),
    outlet:settings.NAMA_OUTLET||"DIMSUMTOWN",
    alertBaruMinutes:Number(settings.ALARM_BARU_MENIT||10),
    alertProsesMinutes:Number(settings.ALARM_DIPROSES_MENIT||30),
    alertSiapMinutes:Number(settings.ALARM_SIAP_DIAMBIL_MENIT||15)
  };
  const data = {menu:menu, staff:staff, config:config, promos:getActiveCashierPromos_()};
  cache.put(key, JSON.stringify(data), 300);
  return data;
}

function getCashierOrders() {
  const ss = getDb_();
  const sh = ss.getSheetByName("TRANSAKSI");
  // Only inspect a bounded tail of the transaction sheet for the live cashier queue.
  const last = sh ? sh.getLastRow() : 0;
  if (!sh || last < 2) return {orders:[]};
  const width = sh.getLastColumn();
  const headers = sh.getRange(1,1,1,width).getValues()[0].map(String);
  const idIndex = headers.indexOf("ID_TRANSAKSI");
  if (idIndex < 0) throw new Error("Kolom ID_TRANSAKSI tidak ditemukan di TRANSAKSI.");
  const count = Math.min(300, last-1);
  const start = last-count+1;
  const rows = sh.getRange(start,1,count,width).getValues();
  const orders = rows.filter(r => String(r[idIndex] || "").trim() !== "").map(r => {
    const o={}; headers.forEach((h,i)=>o[h]=serialize_(r[i])); return normalizeOrder_(o);
  });
  orders.sort((a,b)=>String(a.WAKTU).localeCompare(String(b.WAKTU)));
  return {orders:orders, config:getConfig_()};
}

function clearCashierMasterCache_() {
  const c = CacheService.getScriptCache();
  c.remove("DIMSUMTOWN_CASHIER_MASTER_V2");
  c.remove("DIMSUMTOWN_CASHIER_MASTER_FAST_V4");
}

function getAppData(ownerToken) {
  assertOwnerSession_(ownerToken);
  const ss = getDb_();
  const cache = CacheService.getScriptCache();
  let master = null;
  const cached = cache.get("DIMSUMTOWN_CASHIER_MASTER_V2");
  if (cached) {
    try { master = JSON.parse(cached); } catch (e) { master = null; }
  }
  if (!master) {
    const allMenu = readObjects_(ss.getSheetByName("MENU"));
    master = {
      menu: allMenu.filter(x => String(x.STATUS).toUpperCase() === "AKTIF"),
      menuAll: allMenu,
      staff: getStaff_(),
      config: getConfig_()
    };
    cache.put("DIMSUMTOWN_CASHIER_MASTER_V2", JSON.stringify(master), 45);
  }
  return {
    menu: master.menu,
    menuAll: master.menuAll,
    staff: master.staff,
    config: master.config,
    promos: getActiveCashierPromos_(),
    orders: readLastObjects_(ss.getSheetByName("TRANSAKSI"), 150).map(normalizeOrder_).sort((a,b) => String(a.WAKTU).localeCompare(String(b.WAKTU)))
  };
}

function readLastObjects_(sh, limit) {
  if (!sh) return [];
  const last = sh.getLastRow();
  if (last < 2) return [];
  const headers = sh.getRange(1,1,1,sh.getLastColumn()).getValues()[0].map(String);
  const idCol = Math.max(1, headers.indexOf("ID_TRANSAKSI") + 1);
  // Find the last real transaction row using the ID column. Formatting or stray
  // values elsewhere on the sheet must not push recent transactions out of view.
  const ids = sh.getRange(2,idCol,last-1,1).getDisplayValues();
  let actualLast = 1;
  for (let i=ids.length-1;i>=0;i--) {
    if (String(ids[i][0]).trim() !== "") { actualLast = i+2; break; }
  }
  if (actualLast < 2) return [];
  const count = Math.min(Math.max(1, Number(limit) || 250), actualLast-1);
  const start = actualLast-count+1;
  const rows = sh.getRange(start,1,count,sh.getLastColumn()).getValues();
  return rows.filter(r=>String(r[idCol-1]||"").trim()!=="").map(r=>{
    const o={}; headers.forEach((h,i)=>o[h]=serialize_(r[i])); return o;
  });
}

function getConfig_() {
  const sh = getDb_().getSheetByName("PENGATURAN");
  const out = {};
  if (sh && sh.getLastRow() > 1) sh.getRange(2,1,sh.getLastRow()-1,2).getValues().forEach(r => out[String(r[0])] = r[1]);
  return {capacity: Number(out.KAPASITAS_SLOT || 5), slotMinutes: Number(out.DURASI_SLOT_MENIT || 30), outlet: out.NAMA_OUTLET || "DIMSUMTOWN", alertBaruMinutes:Number(out.ALARM_BARU_MENIT||10), alertProsesMinutes:Number(out.ALARM_DIPROSES_MENIT||30), alertSiapMinutes:Number(out.ALARM_SIAP_DIAMBIL_MENIT||15)};
}

function estimatePickupTime_(activeCount, config, now) {
  const current = new Date(now);
  const opening = new Date(current);
  opening.setHours(11,0,0,0);
  const base = current < opening ? opening : current;
  const minutes = Math.max(1, Number(activeCount) || 0) * 20;
  const estimate = new Date(base.getTime() + minutes * 60000);
  estimate.setMinutes(Math.ceil(estimate.getMinutes()/5)*5,0,0);
  return Utilities.formatDate(estimate, Session.getScriptTimeZone(), "HH:mm");
}
function saveOrder(payload) {
  const lock = LockService.getScriptLock();
  let lockAcquired = false;
  try {
    if (!payload || !payload.customer || ((!payload.items || !payload.items.length) && !payload.promoId)) throw new Error("Nama pelanggan dan produk atau promo wajib diisi.");
    const ss = getDb_();
    const config = getConfig_();
    const orderType = String(payload.type || "ONLINE").trim().toUpperCase();
    const isManualDate = orderType === "ONLINE" && payload.pickupMode === "MANUAL";
    const todayLocal = Utilities.formatDate(new Date(), Session.getScriptTimeZone(), "yyyy-MM-dd");
    const selectedDate = isManualDate ? String(payload.pickupDate || "") : "";
    if (isManualDate && !/^\d{4}-\d{2}-\d{2}$/.test(selectedDate)) throw new Error("Pilih tanggal pengambilan terlebih dahulu.");
    if (isManualDate && selectedDate < todayLocal) throw new Error("Tanggal pengambilan tidak boleh sebelum hari ini.");
    const isTodayQueue = isManualDate && selectedDate === todayLocal;
    const isScheduled = isManualDate && selectedDate > todayLocal;
    const date = isManualDate ? selectedDate : "";
    let time = "";
    if (isScheduled) {
      time = String(payload.pickupTime || "");
      if (!/^([01]\d|2[0-3]):[0-5]\d$/.test(time)) throw new Error("Pilih jam pengambilan.");
      if (time < "11:00") throw new Error("Jam pengambilan paling awal adalah pukul 11.00.");
      const slot = timeSlot_(time, config.slotMinutes);
      const count = countSlot_(date, slot);
      if (count >= config.capacity) {
        return {ok:false, full:true, message:"Slot pengambilan sudah penuh.", alternatives: findAlternatives_(date, slot, config)};
      }
    } else if (isTodayQueue) {
      const txSheet = ss.getSheetByName("TRANSAKSI");
      const todayRows = readLastObjects_(txSheet, 300);
      const activeToday = todayRows.filter(o => {
        const stamp = o.WAKTU instanceof Date ? Utilities.formatDate(o.WAKTU, Session.getScriptTimeZone(), "yyyy-MM-dd") : String(o.WAKTU||"").slice(0,10);
        return stamp === todayLocal && ["BARU","DIPROSES","SIAP DIAMBIL"].includes(String(o.STATUS_PESANAN||"").toUpperCase());
      }).length;
      const earliest = estimatePickupTime_(activeToday, config, new Date());
      time = String(payload.pickupTime || "");
      if (!/^([01]\d|2[0-3]):[0-5]\d$/.test(time)) throw new Error("Pilih perkiraan jam pengambilan.");
      if (time < earliest) throw new Error("Antrean produksi saat ini baru memungkinkan pengambilan mulai pukul " + earliest + ". Silakan pilih jam tersebut atau setelahnya.");
    }

    const menu = readObjects_(ss.getSheetByName("MENU"));
    const paymentMethod = orderType === "OFFLINE" ? "Belum dipilih" : String(payload.method || "Tunai");
    const methodKey = paymentMethod.trim().toUpperCase();
    const requestedPayStatus=String(payload.paymentStatus||"").toUpperCase();
    const payStatus=requestedPayStatus==="BELUM DIBAYAR"?"BELUM DIBAYAR":requestedPayStatus==="MENUNGGU VERIFIKASI"?"MENUNGGU VERIFIKASI":((methodKey==="QRIS"||methodKey==="TRANSFER")?"MENUNGGU VERIFIKASI":"BELUM DIBAYAR");
    let promo = null, items = [];
    if (payload.promoId) {
      const todayPromo = Utilities.formatDate(new Date(), TZ, "yyyy-MM-dd");
      promo = readObjects_(ss.getSheetByName("PROMO")).find(x => String(x.ID_PROMO) === String(payload.promoId));
      if (!promo || !promoIsCurrentlyValid_(promo, todayPromo)) throw new Error("Promo sudah tidak berlaku. Muat ulang halaman.");
      const promoDetails = readObjects_(ss.getSheetByName("DETAIL_PROMO")).filter(x => String(x.ID_PROMO) === String(promo.ID_PROMO));
      if (!promoDetails.length) throw new Error("Detail promo belum tersedia.");
      if (String(promo.JENIS_PROMO).toUpperCase() === "SURPRISE") {
        const phone = normalizePhoneForStorage_(payload.customerPhone);
        if (phone.length < 9) throw new Error("Nomor WhatsApp wajib diisi untuk membeli Paket Surprise.");
        const price = Number(promo.HARGA_PAKET || 0);
        if (!Number.isFinite(price) || price <= 0) throw new Error("Harga Paket Surprise tidak valid.");
        // Pembelian Surprise selalu menunggu konfirmasi Owner sebelum hak dapat digunakan.
        const surprisePayStatus = String(payload.paymentStatus||"").toUpperCase()==="BELUM DIBAYAR"?"BELUM DIBAYAR":"MENUNGGU VERIFIKASI";
        lock.waitLock(20000); lockAcquired = true;
    const id = nextOrderId_(), now = new Date();
        const tx = {ID_TRANSAKSI:id,WAKTU:now,JENIS:"SURPRISE",PLATFORM:String(payload.platform||"ORDER ONLINE"),KODE_PESANAN:id,NAMA_PELANGGAN:String(payload.customer),NO_TELEPON:phone,ALAMAT:"",SUBTOTAL:price,DISKON:0,TOTAL:price,METODE_BAYAR:paymentMethod,STATUS_BAYAR:surprisePayStatus,STATUS_PESANAN:"DISIMPAN",CATATAN:"PEMBELIAN PAKET SURPRISE · DISIMPAN UNTUK PENGAMBILAN",DIBUAT_OLEH:"ORDER ONLINE",TANGGAL_AMBIL:"",WAKTU_AMBIL:"",MODE_PENGERJAAN:"KEEP_SURPRISE",UANG_DITERIMA:0,KEMBALIAN:0,KODE_PROMO:promo.KODE_PROMO||"",NAMA_PROMO:promo.NAMA_PROMO||""};
        appendObject_("TRANSAKSI", tx);
        const rights = promoDetails.map(it => {
          const m = menu.find(x => String(x.SKU) === String(it.SKU));
          if (!m) throw new Error("Menu dalam Paket Surprise tidak ditemukan: " + it.SKU);
          const qty = Math.max(1, Math.floor(Number(it.QTY)||1));
          return {ID_HAK:"HAK-"+Utilities.getUuid().replace(/-/g,"").slice(0,10).toUpperCase(),ID_PEMBELIAN:id,ID_PROMO:promo.ID_PROMO,NAMA_PROMO:promo.NAMA_PROMO,NAMA_PELANGGAN:String(payload.customer),NO_TELEPON:phone,SKU:m.SKU,NAMA_MENU:m.NAMA,QTY_AWAL:qty,QTY_TERPAKAI:0,SISA_HAK:qty,STATUS:"MENUNGGU_PEMBAYARAN",DIBUAT_PADA:now};
        });
        appendObjectsBatch_("HAK_SURPRISE", rights);
        promoDetails.forEach(it=>{const m=menu.find(x=>String(x.SKU)===String(it.SKU));if(m)items.push({sku:m.SKU,name:m.NAMA,price:0,qty:Math.max(1,Math.floor(Number(it.QTY)||1)),note:"HAK PAKET SURPRISE",line:0});});
        appendObjectsBatch_("DETAIL_TRANSAKSI",items.map((it,i)=>({ID_DETAIL:id+"-"+(i+1),ID_TRANSAKSI:id,SKU:it.sku,NAMA_PRODUK:it.name,HARGA:0,QTY:it.qty,CATATAN:it.note,TOTAL_BARIS:0})));
        log_("PEMBELIAN SURPRISE ONLINE",id,String(payload.customer)+" · "+promo.KODE_PROMO);
        const receiptOrder=Object.assign({},tx,{WAKTU:now.toISOString()});
        return {ok:true,id,total:price,status:"DISIMPAN",paymentStatus:surprisePayStatus,surprisePurchase:true,order:receiptOrder,items:items.map(it=>({NAMA_PRODUK:it.name,QTY:it.qty,TOTAL_BARIS:0}))};
      }
      promoDetails.forEach(it=>{
        const m=menu.find(x=>String(x.SKU)===String(it.SKU)&&String(x.STATUS).toUpperCase()==="AKTIF");
        if(!m) throw new Error("Menu promo tidak aktif atau tidak ditemukan: "+it.SKU);
        const qty=Math.max(1,Math.floor(Number(it.QTY)||1)), role=String(it.PERAN||"BELI").toUpperCase();
        const unit=role==="BONUS"?0:(String(it.JENIS_PENAWARAN)==="HARGA_KHUSUS"?Number(it.HARGA_PROMO)||0:Number(m.HARGA)||0);
        items.push({sku:m.SKU,name:m.NAMA,price:unit,qty,note:role==="BONUS"?"BONUS PROMO "+String(promo.KODE_PROMO):"PROMO "+String(promo.KODE_PROMO),line:unit*qty});
      });
    }
    (payload.items||[]).forEach(it=>{
      const p=menu.find(m=>String(m.SKU)===String(it.sku)&&String(m.STATUS).toUpperCase()==="AKTIF");
      if(!p) throw new Error("Produk tidak ditemukan atau tidak aktif: "+it.sku);
      const qty=Math.max(1,Math.floor(Number(it.qty)||1));
      items.push({sku:p.SKU,name:p.NAMA,price:Number(p.HARGA)||0,qty,note:String(it.note||""),line:(Number(p.HARGA)||0)*qty});
    });
    if(!items.length) throw new Error("Pilih minimal satu menu atau promo.");
    const subtotal = items.reduce((s,x)=>s+x.line,0);
    lock.waitLock(20000); lockAcquired = true;
    const id = nextOrderId_();
    const mode = isScheduled ? "MENDEKATI" : "ANTREAN";
    const orderStatus = isScheduled && mode === "MENDEKATI" ? "TERJADWAL" : "BARU";
    const tx = {
      ID_TRANSAKSI:id, WAKTU:new Date(), JENIS:orderType,
      PLATFORM:String(payload.platform||""), KODE_PESANAN:id, NAMA_PELANGGAN:String(payload.customer),
      NO_TELEPON:orderType==="ONLINE"?normalizePhoneForStorage_(payload.customerPhone):"",
      ALAMAT:orderType==="ONLINE"?String(payload.customerAddress||""):"",
      SUBTOTAL:subtotal, DISKON:0, TOTAL:subtotal, METODE_BAYAR:paymentMethod,
      STATUS_BAYAR:payStatus, STATUS_PESANAN:orderStatus, CATATAN:String(payload.note||""),
      DIBUAT_OLEH:String(payload.createdBy || "ORDER ONLINE"), TANGGAL_AMBIL:date, WAKTU_AMBIL:time,
      MODE_PENGERJAAN:mode, UANG_DITERIMA:0, KEMBALIAN:0, BUKTI_BAYAR:"",
      KODE_PROMO:promo?promo.KODE_PROMO:"", NAMA_PROMO:promo?promo.NAMA_PROMO:""
    };
    appendObject_("TRANSAKSI", tx);
    const detailObjects = items.map((it,i)=>({
      ID_DETAIL:id+"-"+(i+1), ID_TRANSAKSI:id, SKU:it.sku, NAMA_PRODUK:it.name,
      HARGA:it.price, QTY:it.qty, CATATAN:it.note, TOTAL_BARIS:it.line
    }));
    appendObjectsBatch_("DETAIL_TRANSAKSI", detailObjects);
    log_("PESANAN BARU", id, "Order diterima");
    const receiptOrder = Object.assign({}, tx, {WAKTU:tx.WAKTU.toISOString()});
    const receiptItems = items.map(it=>({NAMA_PRODUK:it.name,QTY:it.qty,TOTAL_BARIS:it.line}));
    return {ok:true,id:id,total:subtotal,status:orderStatus,paymentStatus:payStatus,order:receiptOrder,items:receiptItems};
  } finally {
    if (lockAcquired) lock.releaseLock();
  }
}


// Retry-safe API. Apps Script lock is held across lookup and the single write operation.
function saveCashierOrderIdempotent(payload) {
  payload=Object.assign({},payload||{});
  const clientId=String(payload.clientTransactionId||payload.transactionId||"").trim();
  if(!/^DT-[0-9]{13}-[0-9]{6}$/.test(clientId)) throw new Error("ID transaksi perangkat tidak valid.");
  payload._clientTransactionId=clientId;
  return saveCashierOrder(payload);
}

function saveCashierOrder(payload) {
  const lock = LockService.getScriptLock();
  let lockAcquired = false;
  try {
    if (!payload || !String(payload.createdBy || "").trim()) throw new Error("Pilih nama petugas terlebih dahulu.");
    lock.waitLock(20000); lockAcquired = true;
    const ss=getDb_(), txSh=ss.getSheetByName("TRANSAKSI"), detailSh=ss.getSheetByName("DETAIL_TRANSAKSI");
    const clientId=String(payload._clientTransactionId || "").trim();
    if(clientId){
      const existing=findRow_(txSh,"ID_TRANSAKSI",clientId);
      if(existing){
        const tx=readObjects_(txSh).find(x=>String(x.ID_TRANSAKSI)===clientId)||{};
        const details=readObjects_(detailSh).filter(x=>String(x.ID_TRANSAKSI)===clientId);
        return {ok:true,id:clientId,total:Number(tx.TOTAL)||0,change:Number(tx.KEMBALIAN)||0,
          amountReceived:Number(tx.UANG_DITERIMA)||0,duplicate:true,
          items:details.map(x=>({NAMA_PRODUK:x.NAMA_PRODUK,QTY:Number(x.QTY)||0,HARGA:Number(x.HARGA)||0,TOTAL_BARIS:Number(x.TOTAL_BARIS)||0}))};
      }
    }
    const menu=readObjects_(ss.getSheetByName("MENU"));
    let promo=null, sourceItems=[];
    if(payload.promoId){
      const today=Utilities.formatDate(new Date(),TZ,"yyyy-MM-dd");
      const all=readObjects_(ss.getSheetByName("PROMO"));
      promo=all.find(p=>String(p.ID_PROMO)===String(payload.promoId));
      if(!promo || !["LANGSUNG","SURPRISE"].includes(String(promo.JENIS_PROMO).toUpperCase()) || !promoIsCurrentlyValid_(promo,today)) throw new Error("Promo sudah tidak berlaku. Muat ulang daftar promo.");
      sourceItems=readObjects_(ss.getSheetByName("DETAIL_PROMO")).filter(d=>String(d.ID_PROMO)===String(promo.ID_PROMO));
      if(!sourceItems.length) throw new Error("Isi promo tidak ditemukan.");
      if(String(promo.JENIS_PROMO).toUpperCase()==="SURPRISE") {
        const phone=normalizePhoneForStorage_(payload.phone);
        if(phone.length<8) throw new Error("Nomor WhatsApp wajib diisi untuk pembelian Paket Surprise.");
        const price=Number(promo.HARGA_PAKET||0);
        if(!Number.isFinite(price)||price<=0) throw new Error("Harga Paket Surprise tidak valid.");
        const method=String(payload.method||"Tunai");
        const paymentStatus=String(payload.paymentStatus||"SUDAH DIBAYAR").toUpperCase()==="BELUM DIBAYAR"?"BELUM DIBAYAR":"SUDAH DIBAYAR";
        const received=paymentStatus==="BELUM DIBAYAR"?0:(method.toLowerCase()==="tunai"?Number(payload.amountReceived):price);
        if(!Number.isFinite(received)||received<price && paymentStatus==="SUDAH DIBAYAR") throw new Error("Uang diterima kurang dari harga Paket Surprise.");
        const now=new Date(), id=String(payload._clientTransactionId || nextOrderId_()), change=paymentStatus==="BELUM DIBAYAR"?0:Math.max(0,received-price);
        const customer=String(payload.customer||"Pelanggan Surprise").trim().toUpperCase();
        const tx={ID_TRANSAKSI:id,WAKTU:now,JENIS:"OFFLINE",PLATFORM:"KASIR",KODE_PESANAN:id,NAMA_PELANGGAN:customer,NO_TELEPON:phone,SUBTOTAL:price,DISKON:0,TOTAL:price,METODE_BAYAR:method,STATUS_BAYAR:paymentStatus,STATUS_PESANAN:"DISIMPAN",CATATAN:"PEMBELIAN PAKET SURPRISE · HAK DISIMPAN",DIBUAT_OLEH:String(payload.createdBy).trim(),MODE_PENGERJAAN:"KEEP_SURPRISE",UANG_DITERIMA:received,KEMBALIAN:change,KODE_PROMO:promo.KODE_PROMO||"",NAMA_PROMO:promo.NAMA_PROMO||""};
        const th=txSh.getRange(1,1,1,txSh.getLastColumn()).getValues()[0].map(String);formatPhoneColumnAsText_(txSh);txSh.appendRow(th.map(h=>tx[h]!==undefined?tx[h]:""));
        const detailHeaders=detailSh.getRange(1,1,1,detailSh.getLastColumn()).getValues()[0].map(String);
        const rightRows=[];
        sourceItems.forEach((it,i)=>{
          const m=menu.find(x=>String(x.SKU)===String(it.SKU)&&String(x.STATUS).toUpperCase()==="AKTIF");
          if(!m) throw new Error("Produk Paket Surprise tidak ditemukan: "+it.SKU);
          const qty=Math.max(1,Math.floor(Number(it.QTY)||1));
          const detail={ID_DETAIL:id+"-"+(i+1),ID_TRANSAKSI:id,SKU:m.SKU,NAMA_PRODUK:m.NAMA,HARGA:0,QTY:qty,CATATAN:"HAK PAKET SURPRISE",TOTAL_BARIS:0};
          const dh=detailSh.getRange(1,1,1,detailSh.getLastColumn()).getValues()[0].map(String);detailSh.appendRow(dh.map(h=>detail[h]!==undefined?detail[h]:""));
          rightRows.push({ID_HAK:"HAK-"+Utilities.getUuid().replace(/-/g,"").slice(0,10).toUpperCase(),ID_PEMBELIAN:id,ID_PROMO:promo.ID_PROMO,NAMA_PROMO:promo.NAMA_PROMO,NAMA_PELANGGAN:customer,NO_TELEPON:phone,SKU:m.SKU,NAMA_MENU:m.NAMA,QTY_AWAL:qty,QTY_TERPAKAI:0,SISA_HAK:qty,STATUS:"AKTIF",DIBUAT_PADA:now});
        });
        appendObjectsBatch_("HAK_SURPRISE",rightRows);
        if(paymentStatus==="SUDAH DIBAYAR") appendObject_("PEMBAYARAN",{ID_PEMBAYARAN:"BYR-"+Utilities.getUuid().slice(0,8),ID_TRANSAKSI:id,WAKTU:now,METODE:method,NOMINAL:price,STATUS:"SUDAH DIBAYAR",UANG_DITERIMA:received,KEMBALIAN:change});
        log_("PEMBELIAN PAKET SURPRISE",id,customer+" · "+phone+" · "+promo.KODE_PROMO);
        return {ok:true,id,total:price,change,staff:tx.DIBUAT_OLEH,promoCode:promo.KODE_PROMO||"",promoName:promo.NAMA_PROMO||"",surprisePurchase:true,phone,items:sourceItems.map(it=>({NAMA_PRODUK:it.NAMA_MENU||"Menu Surprise",QTY:Number(it.QTY)||1,HARGA:0,TOTAL_BARIS:0,CATATAN:"HAK SURPRISE"}))};
      }
      const promoSkus={};
      sourceItems.forEach(x=>promoSkus[String(x.SKU)]=(promoSkus[String(x.SKU)]||0)+Number(x.QTY||0));
      (payload.items||[]).forEach(extra=>{
        const sku=String(extra.sku||"");
        const qty=Math.max(0,Math.floor(Number(extra.qty)||0));
        const base=promoSkus[sku]||0;
        if(qty<base) throw new Error("Isi utama promo tidak boleh dikurangi.");
        if(qty>base) sourceItems.push({SKU:sku,QTY:qty-base,PERAN:"BELI",JENIS_PENAWARAN:"HARGA_NORMAL"});
        if(!base && qty>0) promoSkus[sku]=qty;
      });
    } else {
      if(!payload.items || !payload.items.length) throw new Error("Pesanan belum lengkap.");
      sourceItems=payload.items.map(it=>({SKU:it.sku,QTY:it.qty,PERAN:"BELI",JENIS_PENAWARAN:"HARGA_NORMAL"}));
    }
    const items=sourceItems.map(it=>{
      const p=menu.find(m=>String(m.SKU)===String(it.SKU)&&String(m.STATUS).toUpperCase()==="AKTIF");
      if(!p) throw new Error("Produk tidak ditemukan atau tidak aktif: "+it.SKU);
      const qty=Math.max(1,Math.floor(Number(it.QTY)||1));
      const role=String(it.PERAN||"BELI").toUpperCase();
      const unit=role==="BONUS"?0:(String(it.JENIS_PENAWARAN)==="HARGA_KHUSUS"?Number(it.HARGA_PROMO):Number(p.HARGA));
      return {sku:p.SKU,name:p.NAMA,price:unit,qty,note:role==="BONUS"?"BONUS PROMO "+String(promo&&promo.KODE_PROMO||""):"",line:unit*qty,role};
    });
    const total=items.reduce((n,x)=>n+x.line,0);
    const method=String(payload.method||"Tunai");
    const paymentStatus=String(payload.paymentStatus||"SUDAH DIBAYAR").toUpperCase()==="BELUM DIBAYAR"?"BELUM DIBAYAR":"SUDAH DIBAYAR";
    const received=paymentStatus==="BELUM DIBAYAR"?0:(method.toLowerCase()==="tunai"?Number(payload.amountReceived):total);
    if(!Number.isFinite(received)||received<total && paymentStatus==="SUDAH DIBAYAR") throw new Error("Uang diterima kurang dari total transaksi.");
    const change=paymentStatus==="BELUM DIBAYAR"?0:Math.max(0,received-total),id=String(payload._clientTransactionId || nextOrderId_()),now=new Date();
    const phone=normalizePhoneForStorage_(payload.phone||"");
    const tx={ID_TRANSAKSI:id,WAKTU:now,JENIS:"OFFLINE",PLATFORM:"KASIR",KODE_PESANAN:id,NAMA_PELANGGAN:String(payload.customer||"Pelanggan Offline"),NO_TELEPON:phone,SUBTOTAL:total,DISKON:0,TOTAL:total,METODE_BAYAR:method,STATUS_BAYAR:paymentStatus,STATUS_PESANAN:"BARU",CATATAN:String(payload.note||""),DIBUAT_OLEH:String(payload.createdBy).trim(),TANGGAL_AMBIL:"",WAKTU_AMBIL:"",MODE_PENGERJAAN:"ANTREAN",UANG_DITERIMA:received,KEMBALIAN:change,BUKTI_BAYAR:"",KODE_PROMO:promo?promo.KODE_PROMO:"",NAMA_PROMO:promo?promo.NAMA_PROMO:""};
    const txHeaders=txSh.getRange(1,1,1,txSh.getLastColumn()).getValues()[0].map(String);
    if(phone)formatPhoneColumnAsText_(txSh);
    txSh.appendRow(txHeaders.map(h=>tx[h]!==undefined?tx[h]:""));
    const detailHeaders=detailSh.getRange(1,1,1,detailSh.getLastColumn()).getValues()[0].map(String);
    const detailRows=items.map((it,i)=>{const obj={ID_DETAIL:id+"-"+(i+1),ID_TRANSAKSI:id,SKU:it.sku,NAMA_PRODUK:it.name,HARGA:it.price,QTY:it.qty,CATATAN:it.note,TOTAL_BARIS:it.line};return detailHeaders.map(h=>obj[h]!==undefined?obj[h]:"");});
    if(detailRows.length)detailSh.getRange(detailSh.getLastRow()+1,1,detailRows.length,detailHeaders.length).setValues(detailRows);
    log_("PESANAN KASIR",id,(promo?"Promo "+promo.KODE_PROMO+" digunakan":"Transaksi offline")+" · "+paymentStatus);
    return {ok:true,id,total,change,staff:tx.DIBUAT_OLEH,paymentStatus,phone:String(payload.phone||""),customer:tx.NAMA_PELANGGAN,method,promoCode:promo?promo.KODE_PROMO:"",promoName:promo?promo.NAMA_PROMO:"",items:items.map(x=>({NAMA_PRODUK:x.name,QTY:x.qty,HARGA:x.price,TOTAL_BARIS:x.line,CATATAN:x.note}))};
  } finally { if (lockAcquired) lock.releaseLock(); }
}


/* ===== HAK PROMO KHUSUS: dibeli Owner, diklaim melalui Kasir > Cari Hak ===== */
function ownerKeepPromo(token,payload) {
  assertOwnerSession_(token);
  const lock=LockService.getScriptLock(); lock.waitLock(20000);
  try {
    payload=payload||{};
    const phone=normalizePhoneForStorage_(payload.phone);
    const customer=String(payload.customer||"").trim().toUpperCase();
    const staff="OWNER";
    if(customer.length<2) throw new Error("Nama pelanggan wajib diisi.");
    if(phone.length<8) throw new Error("Nomor telepon/WhatsApp wajib diisi.");
    const ss=getDb_();
    let hakPromoSh=ss.getSheetByName("HAK_PROMO");
    if(!hakPromoSh){hakPromoSh=ss.insertSheet("HAK_PROMO");hakPromoSh.getRange(1,1,1,SHEETS.HAK_PROMO.length).setValues([SHEETS.HAK_PROMO]);hakPromoSh.setFrozenRows(1);}
    const promos=readObjects_(ss.getSheetByName("PROMO"));
    const today=Utilities.formatDate(new Date(),TZ,"yyyy-MM-dd");
    const promo=promos.find(p=>String(p.ID_PROMO)===String(payload.promoId));
    if(!promo || !["LANGSUNG","SURPRISE"].includes(String(promo.JENIS_PROMO).toUpperCase()) || !promoIsCurrentlyValid_(promo,today))
      throw new Error("Pilih promo aktif yang masih berlaku.");
    const details=readObjects_(ss.getSheetByName("DETAIL_PROMO")).filter(x=>String(x.ID_PROMO)===String(promo.ID_PROMO));
    if(!details.length) throw new Error("Komponen promo tidak ditemukan.");
    const menu=readObjects_(ss.getSheetByName("MENU"));
    const items=details.map(it=>{
      const m=menu.find(x=>String(x.SKU)===String(it.SKU)&&String(x.STATUS).toUpperCase()==="AKTIF");
      if(!m) throw new Error("Menu promo tidak aktif: "+it.SKU);
      const qty=Math.max(1,Math.floor(Number(it.QTY)||1));
      const role=String(it.PERAN||"BELI").toUpperCase();
      const offer=String(it.JENIS_PENAWARAN||"HARGA_NORMAL").toUpperCase();
      const price=role==="BONUS"?0:offer==="HARGA_KHUSUS"?Number(it.HARGA_PROMO):Number(m.HARGA);
      if(!Number.isFinite(price)||price<0) throw new Error("Harga promo tidak valid.");
      return {sku:m.SKU,name:m.NAMA,qty,price,line:qty*price,role};
    });
    const isSurprise=String(promo.JENIS_PROMO).toUpperCase()==="SURPRISE";
    if(isSurprise) items.forEach(x=>{x.price=0;x.line=0;});
    const total=isSurprise?Number(promo.HARGA_PAKET||0):items.reduce((s,x)=>s+x.line,0);
    if(!Number.isFinite(total)||total<0) throw new Error("Total promo tidak valid.");
    const method=String(payload.method||"Tunai");
    const paymentStatus=String(payload.paymentStatus||"SUDAH DIBAYAR").toUpperCase()==="BELUM DIBAYAR"?"BELUM DIBAYAR":"SUDAH DIBAYAR";
    const received=paymentStatus==="BELUM DIBAYAR"?0:(method.toLowerCase()==="tunai"?Number(payload.amountReceived):total);
    if(!Number.isFinite(received)||received<total && paymentStatus==="SUDAH DIBAYAR") throw new Error("Pembayaran kurang dari total promo.");
    const now=new Date(),id=nextOrderId_(),change=paymentStatus==="BELUM DIBAYAR"?0:Math.max(0,received-total);
    const tx={ID_TRANSAKSI:id,WAKTU:now,JENIS:"OFFLINE",PLATFORM:"OWNER KEEP PROMO",KODE_PESANAN:id,NAMA_PELANGGAN:customer,NO_TELEPON:phone,SUBTOTAL:total,DISKON:0,TOTAL:total,METODE_BAYAR:method,STATUS_BAYAR:paymentStatus,STATUS_PESANAN:"DISIMPAN",CATATAN:"KEEP "+(isSurprise?"SURPRISE":"PROMO")+" · HAK DISIMPAN UNTUK DIJADWALKAN DI KASIR",DIBUAT_OLEH:staff,MODE_PENGERJAAN:"KEEP_PROMO",UANG_DITERIMA:received,KEMBALIAN:change,KODE_PROMO:promo.KODE_PROMO||"",NAMA_PROMO:promo.NAMA_PROMO||""};
    const txSh=ss.getSheetByName("TRANSAKSI"), th=txSh.getRange(1,1,1,txSh.getLastColumn()).getValues()[0].map(String);
    formatPhoneColumnAsText_(txSh);
    txSh.appendRow(th.map(h=>tx[h]!==undefined?tx[h]:""));
    const detailSh=ss.getSheetByName("DETAIL_TRANSAKSI"), dh=detailSh.getRange(1,1,1,detailSh.getLastColumn()).getValues()[0].map(String);
    const dr=items.map((it,i)=>{const o={ID_DETAIL:id+"-"+(i+1),ID_TRANSAKSI:id,SKU:it.sku,NAMA_PRODUK:it.name,HARGA:it.price,QTY:it.qty,CATATAN:"KEEP PROMO "+promo.KODE_PROMO,TOTAL_BARIS:it.line};return dh.map(h=>o[h]!==undefined?o[h]:"");});
    if(dr.length)detailSh.getRange(detailSh.getLastRow()+1,1,dr.length,dh.length).setValues(dr);
    appendObjectsBatch_("HAK_PROMO",items.map(it=>({ID_HAK:"HP-"+Utilities.getUuid().replace(/-/g,"").slice(0,10).toUpperCase(),ID_PEMBELIAN:id,ID_PROMO:promo.ID_PROMO,KODE_PROMO:promo.KODE_PROMO,NAMA_PROMO:promo.NAMA_PROMO,NAMA_PELANGGAN:customer,NO_TELEPON:phone,SKU:it.sku,NAMA_MENU:it.name,HARGA_SATUAN:it.price,QTY_AWAL:it.qty,QTY_TERPAKAI:0,SISA_HAK:it.qty,STATUS:paymentStatus==="SUDAH DIBAYAR"?"AKTIF":"MENUNGGU_PEMBAYARAN",DIBUAT_PADA:now,ID_PENGAMBILAN:""})));
    if(paymentStatus==="SUDAH DIBAYAR") appendObject_("PEMBAYARAN",{ID_PEMBAYARAN:"BYR-"+Utilities.getUuid().slice(0,8),ID_TRANSAKSI:id,WAKTU:now,METODE:method,NOMINAL:total,STATUS:"SUDAH DIBAYAR",UANG_DITERIMA:received,KEMBALIAN:change});
    log_("KEEP PROMO DIBUAT",id,customer+" · "+phone+" · "+promo.KODE_PROMO+" · "+paymentStatus);
    return {ok:true,id:id,total:total,change:change,rightsCreated:items.length,paymentStatus,phone,customer,method,items:items.map(x=>({NAMA_PRODUK:x.name,QTY:x.qty,HARGA:x.price,TOTAL_BARIS:x.line}))};
  } finally {lock.releaseLock();}
}
function findPromoRights(phone) {
  const q=normalizePhoneKey_(phone);
  if(q.length<8) throw new Error("Masukkan nomor telepon/WhatsApp yang valid.");
  const ss=getDb_();
  let sh=ss.getSheetByName("HAK_PROMO");
  if(!sh){sh=ss.insertSheet("HAK_PROMO");sh.getRange(1,1,1,SHEETS.HAK_PROMO.length).setValues([SHEETS.HAK_PROMO]);sh.setFrozenRows(1);}
  const rows=readObjects_(sh);
  const matches=rows.filter(x=>{const p=normalizePhoneKey_(x.NO_TELEPON);return p===q||p.endsWith(q)||q.endsWith(p);})
    .filter(x=>Number(x.SISA_HAK||0)>0 && String(x.STATUS||"").toUpperCase()==="AKTIF");
  const groups={};
  matches.forEach(x=>{const id=String(x.ID_PEMBELIAN);if(!groups[id])groups[id]={idPembelian:id,nama:x.NAMA_PELANGGAN,phone:x.NO_TELEPON,namaPromo:x.NAMA_PROMO,kodePromo:x.KODE_PROMO,items:[]};groups[id].items.push({idHak:x.ID_HAK,sku:x.SKU,namaMenu:x.NAMA_MENU,qtyAwal:Number(x.QTY_AWAL)||0,terpakai:Number(x.QTY_TERPAKAI)||0,sisa:Number(x.SISA_HAK)||0});});
  return Object.keys(groups).map(k=>groups[k]);
}
function claimPromoRights(payload) {
  const lock = LockService.getScriptLock();
  let lockAcquired = false;
  try {
    lock.waitLock(20000);
    lockAcquired = true;
    payload = payload || {};
    const purchase = String(payload.idPembelian || "");
    const staff = String(payload.staff || "Kasir").trim();
    if (!purchase) throw new Error("Pilih hak promo yang akan diambil.");
    const ss = getDb_();
    const rightsSh = ss.getSheetByName("HAK_PROMO");
    const rights = readObjects_(rightsSh).filter(x =>
      String(x.ID_PEMBELIAN) === purchase &&
      String(x.STATUS).toUpperCase() === "AKTIF" &&
      Number(x.SISA_HAK || 0) > 0
    );
    if (!rights.length) throw new Error("Hak promo sudah habis atau sudah pernah diklaim.");
    if (rights.some(x => String(x.ID_PENGAMBILAN || "").trim())) {
      throw new Error("Hak promo ini sudah memiliki transaksi pengambilan.");
    }

    const id = nextOrderId_();
    const now = new Date();
    const txSh = ss.getSheetByName("TRANSAKSI");
    const detailSh = ss.getSheetByName("DETAIL_TRANSAKSI");
    const qty = rights.reduce((sum, x) => sum + (Number(x.SISA_HAK) || 0), 0);
    const tx = {
      ID_TRANSAKSI:id, WAKTU:now, JENIS:"OFFLINE", PLATFORM:"KASIR CARI HAK",
      KODE_PESANAN:id, NAMA_PELANGGAN:rights[0].NAMA_PELANGGAN,
      NO_TELEPON:rights[0].NO_TELEPON, SUBTOTAL:0, DISKON:0, TOTAL:0,
      METODE_BAYAR:"HAK PROMO", STATUS_BAYAR:"SUDAH DIBAYAR",
      STATUS_PESANAN:"BARU", CATATAN:"PENGAMBILAN KEEP PROMO · " + rights[0].KODE_PROMO,
      DIBUAT_OLEH:staff, MODE_PENGERJAAN:"ANTREAN", UANG_DITERIMA:0,
      KEMBALIAN:0, KODE_PROMO:rights[0].KODE_PROMO, NAMA_PROMO:rights[0].NAMA_PROMO
    };
    const th = txSh.getRange(1,1,1,txSh.getLastColumn()).getValues()[0].map(String);
    txSh.appendRow(th.map(h => tx[h] !== undefined ? tx[h] : ""));
    const dh = detailSh.getRange(1,1,1,detailSh.getLastColumn()).getValues()[0].map(String);
    const detailRows = rights.map((x,i) => {
      const q = Number(x.SISA_HAK) || 0;
      const o = {
        ID_DETAIL:id + "-" + (i+1), ID_TRANSAKSI:id, SKU:x.SKU,
        NAMA_PRODUK:x.NAMA_MENU, HARGA:0, QTY:q,
        CATATAN:"KLAIM KEEP PROMO " + x.KODE_PROMO, TOTAL_BARIS:0
      };
      return dh.map(h => o[h] !== undefined ? o[h] : "");
    });
    if (detailRows.length) {
      detailSh.getRange(detailSh.getLastRow()+1,1,detailRows.length,dh.length).setValues(detailRows);
    }
    rights.forEach(x => {
      const row = findRow_(rightsSh,"ID_HAK",x.ID_HAK);
      if (!row) throw new Error("Baris hak promo tidak ditemukan: " + x.ID_HAK);
      setCellByHeader_(rightsSh,row,"QTY_TERPAKAI",(Number(x.QTY_TERPAKAI)||0)+(Number(x.SISA_HAK)||0));
      setCellByHeader_(rightsSh,row,"SISA_HAK",0);
      setCellByHeader_(rightsSh,row,"STATUS","HABIS");
      setCellByHeader_(rightsSh,row,"ID_PENGAMBILAN",id);
    });
    log_("HAK PROMO DIKLAIM",id,rights[0].NAMA_PELANGGAN+" · "+rights[0].KODE_PROMO+" · "+qty+" item");
    return {ok:true,id:id,items:qty};
  } finally {
    if (lockAcquired) lock.releaseLock();
  }
}

function updateOrderStatus(id, status) {
  const allowed = ["BARU","DIPROSES","SIAP DIAMBIL","SELESAI","TERJADWAL"];
  status=String(status||"").toUpperCase();
  if (allowed.indexOf(status) < 0) throw new Error("Status pesanan tidak valid.");
  const lock=LockService.getScriptLock(); lock.waitLock(20000);
  try {
    const sh = getDb_().getSheetByName("TRANSAKSI");
    const row = findRow_(sh,"ID_TRANSAKSI",id);
    if (!row) throw new Error("Pesanan tidak ditemukan.");
    const before=String(getCellByHeader_(sh,row,"STATUS_PESANAN")||"").toUpperCase();
    setCellByHeader_(sh,row,"STATUS_PESANAN",status);
    const now = new Date();
    if (status === "DIPROSES" && before!=="DIPROSES") setCellByHeader_(sh,row,"WAKTU_MULAI_PROSES",now);
    if (status === "SIAP DIAMBIL") setCellByHeader_(sh,row,"WAKTU_SIAP_DIAMBIL",now);
    if (status === "SELESAI" && before!=="SELESAI") {
      setCellByHeader_(sh,row,"WAKTU_SELESAI",now);
      completeSurprisePickupForOrder_(id,now);
    }
    log_("STATUS PESANAN",id,status);
    return true;
  } finally { lock.releaseLock(); }
}

function releaseScheduledOrder(id,ownerToken) {
  assertOwnerSession_(ownerToken);
  return updateOrderStatus(id,"BARU");
}

function updatePayment(id, status, amountReceived, proof, ownerToken) {
  if(String(status||"").toUpperCase()==="SUDAH DIBAYAR") assertOwnerSession_(ownerToken);
  const allowed = ["BELUM DIBAYAR","MENUNGGU VERIFIKASI","SUDAH DIBAYAR"];
  if (allowed.indexOf(status) < 0) throw new Error("Status pembayaran tidak valid.");
  const sh = getDb_().getSheetByName("TRANSAKSI");
  const row = findRow_(sh,"ID_TRANSAKSI",id);
  if (!row) throw new Error("Pesanan tidak ditemukan.");
  const total = Number(getCellByHeader_(sh,row,"TOTAL")) || 0;
  const received = Math.max(0,Number(amountReceived)||0);
  const change = status === "SUDAH DIBAYAR" ? Math.max(0,received-total) : 0;
  setCellByHeader_(sh,row,"STATUS_BAYAR",status);
  if (status === "SUDAH DIBAYAR") {
    setCellByHeader_(sh,row,"UANG_DITERIMA",received || total);
    setCellByHeader_(sh,row,"KEMBALIAN",change);
  }
  if (proof) setCellByHeader_(sh,row,"BUKTI_BAYAR",String(proof));
  if (status === "SUDAH DIBAYAR") {
    const tx=readObjects_(sh).find(x=>String(x.ID_TRANSAKSI)===String(id));
    if (tx && String(tx.MODE_PENGERJAAN||"")==="KEEP_SURPRISE") {
      const rightsSh=getDb_().getSheetByName("HAK_SURPRISE");
      readObjects_(rightsSh).filter(x=>String(x.ID_PEMBELIAN)===String(id) && String(x.STATUS)==="MENUNGGU_PEMBAYARAN").forEach(x=>{const rr=findRow_(rightsSh,"ID_HAK",x.ID_HAK);if(rr)setCellByHeader_(rightsSh,rr,"STATUS","AKTIF");});
    }
    if (tx && String(tx.MODE_PENGERJAAN||"")==="KEEP_PROMO") {
      const rightsSh=getDb_().getSheetByName("HAK_PROMO");
      if (rightsSh) readObjects_(rightsSh).filter(x=>String(x.ID_PEMBELIAN)===String(id) && String(x.STATUS)==="MENUNGGU_PEMBAYARAN").forEach(x=>{const rr=findRow_(rightsSh,"ID_HAK",x.ID_HAK);if(rr)setCellByHeader_(rightsSh,rr,"STATUS","AKTIF");});
    }
  }
  log_("PEMBAYARAN",id,status);
  return {status:status,change:change};
}

function getOrderDetails(id) {
  const ss = getDb_();
  const tx = readObjects_(ss.getSheetByName("TRANSAKSI")).find(x=>String(x.ID_TRANSAKSI)===String(id));
  if (!tx) throw new Error("Transaksi tidak ditemukan.");
  const details = readObjects_(ss.getSheetByName("DETAIL_TRANSAKSI")).filter(x=>String(x.ID_TRANSAKSI)===String(id));
  let surprisePickup = null;
  if (String(tx.JENIS||"").toUpperCase()==="SURPRISE" || String(tx.METODE_BAYAR||"").toUpperCase()==="HAK SURPRISE") {
    const pickup = readObjects_(ss.getSheetByName("RIWAYAT_PENGAMBILAN")).find(x=>String(x.ID_TRANSAKSI)===String(id));
    if (pickup) {
      const hak = readObjects_(ss.getSheetByName("HAK_SURPRISE")).find(x=>String(x.ID_HAK)===String(pickup.ID_HAK));
      if (hak) surprisePickup = {
        qty: Number(pickup.QTY_DIMINTA||0),
        sisa: Number(hak.SISA_HAK||0),
        awal: Number(hak.QTY_AWAL||0),
        terpakai: Number(hak.QTY_TERPAKAI||0),
        status: String(pickup.STATUS||tx.STATUS_PESANAN||"")
      };
    }
  }
  return {order:normalizeOrder_(tx),items:details,surprisePickup:surprisePickup};
}

function countSlot_(date, slot) {
  const sh = getDb_().getSheetByName("TRANSAKSI");
  return readObjects_(sh).filter(o => String(o.TANGGAL_AMBIL)===date && timeSlot_(String(o.WAKTU_AMBIL||""),getConfig_().slotMinutes)===slot && String(o.STATUS_PESANAN)!=="SELESAI").length;
}

function findAlternatives_(date, slot, config) {
  const [h,m]=slot.split(":").map(Number);
  const base=new Date(2000,0,1,h,m);
  const out=[];
  for(let i=1;i<=6;i++){
    const d=new Date(base.getTime()+i*config.slotMinutes*60000);
    const t=Utilities.formatDate(d,TZ,"HH:mm");
    if(countSlot_(date,t)<config.capacity) out.push(t);
    if(out.length===3) break;
  }
  return out;
}

function timeSlot_(time, minutes) {
  if (!/^([01]\d|2[0-3]):[0-5]\d$/.test(time)) return "";
  const p=time.split(":").map(Number);
  const m=Math.floor(p[1]/minutes)*minutes;
  return String(p[0]).padStart(2,"0")+":"+String(m).padStart(2,"0");
}

function nextOrderId_() {
  const sh=getDb_().getSheetByName("TRANSAKSI");
  const today=Utilities.formatDate(new Date(),TZ,"yyyyMMdd");
  const ids=sh.getLastRow()>1?sh.getRange(2,1,sh.getLastRow()-1,1).getValues().flat():[];
  const prefix="DT-"+today+"-";
  const seq=ids.filter(x=>String(x).indexOf(prefix)===0).length+1;
  return prefix+String(seq).padStart(3,"0");
}

function readObjects_(sh) {
  if (!sh || sh.getLastRow()<2) return [];
  const values=sh.getDataRange().getValues();
  const headers=values[0].map(String);
  return values.slice(1).filter(r=>r.some(v=>v!=="")).map(r=>{
    const o={};
    headers.forEach((h,i)=>o[h]=serialize_(r[i]));
    return o;
  });
}

function serialize_(v) {
  return v instanceof Date ? Utilities.formatDate(v,TZ,"yyyy-MM-dd'T'HH:mm:ss") : v;
}

function normalizeOrder_(o) {
  return Object.assign({},o,{
    ID_TRANSAKSI:String(o.ID_TRANSAKSI||"").trim(),
    JENIS:String(o.JENIS||"").trim().toUpperCase(),
    STATUS_PESANAN:String(o.STATUS_PESANAN||"BARU").trim().toUpperCase(),
    STATUS_BAYAR:String(o.STATUS_BAYAR||"BELUM DIBAYAR").trim().toUpperCase(),
    TOTAL:Number(o.TOTAL)||0,
    TANGGAL_AMBIL:String(o.TANGGAL_AMBIL||"").trim(),
    WAKTU_AMBIL:String(o.WAKTU_AMBIL||"").trim()
  });
}

function formatPhoneColumnAsText_(sh) {
  if(!sh) return;
  const headers=sh.getRange(1,1,1,sh.getLastColumn()).getValues()[0].map(String);
  const col=headers.indexOf("NO_TELEPON")+1;
  if(col) sh.getRange(1,col,sh.getMaxRows(),1).setNumberFormat("@");
}

function repairPhoneNumberColumns_() {
  const ss=getDb_();
  ["TRANSAKSI","HAK_SURPRISE","HAK_PROMO","RIWAYAT_PENGAMBILAN"].forEach(name=>{
    const sh=ss.getSheetByName(name); if(!sh||sh.getLastRow()<2)return;
    const headers=sh.getRange(1,1,1,sh.getLastColumn()).getValues()[0].map(String);
    const col=headers.indexOf("NO_TELEPON")+1; if(!col)return;
    const range=sh.getRange(2,col,sh.getLastRow()-1,1);
    const values=range.getValues().map(row=>{
      const raw=row[0]; if(raw===""||raw===null)return [""];
      const digits=String(raw).replace(/\\D/g,"");
      if(digits.length<8)return [String(raw)];
      return [normalizePhoneForStorage_(digits)];
    });
    range.setNumberFormat("@");
    range.setValues(values);
    sh.getRange(1,col,sh.getMaxRows(),1).setNumberFormat("@");
  });
}

function appendObjectsBatch_(sheetName, objects) {
  if (!objects || !objects.length) return;
  const sh = getDb_().getSheetByName(sheetName);
  const headers = sh.getRange(1,1,1,sh.getLastColumn()).getValues()[0].map(String);
  const phoneCol=headers.indexOf("NO_TELEPON")+1;
  if(phoneCol) sh.getRange(1,phoneCol,sh.getMaxRows(),1).setNumberFormat("@");
  const rows = objects.map(obj => headers.map(h => obj[h] !== undefined ? (h==="NO_TELEPON" ? normalizePhoneForStorage_(obj[h]) : obj[h]) : ""));
  const start = sh.getLastRow() + 1;
  sh.getRange(start,1,rows.length,headers.length).setValues(rows);
}

function appendObject_(sheetName,obj) {
  const sh=getDb_().getSheetByName(sheetName);
  const headers=sh.getRange(1,1,1,sh.getLastColumn()).getValues()[0].map(String);
  const phoneCol=headers.indexOf("NO_TELEPON")+1;
  if(phoneCol) sh.getRange(1,phoneCol,sh.getMaxRows(),1).setNumberFormat("@");
  sh.appendRow(headers.map(h=>obj[h]!==undefined?(h==="NO_TELEPON"?normalizePhoneForStorage_(obj[h]):obj[h]):""));
}

function findRow_(sh,header,value) {
  const headers=sh.getRange(1,1,1,sh.getLastColumn()).getValues()[0].map(String);
  const col=headers.indexOf(header)+1;
  if (!col || sh.getLastRow()<2) return 0;
  const vals=sh.getRange(2,col,sh.getLastRow()-1,1).getValues().flat();
  const i=vals.findIndex(v=>String(v)===String(value));
  return i<0?0:i+2;
}

function setCellByHeader_(sh,row,header,value) {
  const headers=sh.getRange(1,1,1,sh.getLastColumn()).getValues()[0].map(String);
  const col=headers.indexOf(header)+1;
  if (!col) throw new Error("Kolom tidak ditemukan: "+header);
  sh.getRange(row,col).setValue(value);
}
function getCellByHeader_(sh,row,header) {
  const headers=sh.getRange(1,1,1,sh.getLastColumn()).getValues()[0].map(String);
  const col=headers.indexOf(header)+1;
  return col?sh.getRange(row,col).getValue():"";
}
function log_(activity,id,detail) {
  const sh=getDb_().getSheetByName("LOG_AKTIVITAS");
  if(sh) appendObject_("LOG_AKTIVITAS",{WAKTU:new Date(),AKTIVITAS:activity,ID_REFERENSI:id,KETERANGAN:detail,PELAKU:"OWNER"});
}


function getStaff_() {
  const cfg = getDb_().getSheetByName("PENGATURAN");
  if (!cfg || cfg.getLastRow()<2) return ["Owner"];
  const rows=cfg.getRange(2,1,cfg.getLastRow()-1,2).getValues();
  const found=rows.find(r=>String(r[0])==="DAFTAR_PETUGAS");
  return found && found[1] ? String(found[1]).split("|").map(x=>x.trim()).filter(Boolean) : ["Owner"];
}
function setSetting_(key,value) {
  const sh=getDb_().getSheetByName("PENGATURAN");
  const row=findRow_(sh,"KUNCI",key);
  if(row) setCellByHeader_(sh,row,"NILAI",String(value)); else sh.appendRow([key,String(value)]);
}
function saveOwnerSettings(payload,ownerToken) {
  assertOwnerSession_(ownerToken);
  const cap=Math.max(1,Math.floor(Number(payload.capacity)||5));
  const slot=Number(payload.slotMinutes);
  const alarmBaru=Math.max(1,Math.floor(Number(payload.alertBaruMinutes)||10));
  const alarmProses=Math.max(1,Math.floor(Number(payload.alertProsesMinutes)||30));
  const alarmSiap=Math.max(1,Math.floor(Number(payload.alertSiapMinutes)||15));
  if (![15,30,60].includes(slot)) throw new Error("Durasi slot harus 15, 30, atau 60 menit.");
  const staff=(payload.staff||[]).map(x=>String(x).trim()).filter(Boolean);
  if (!staff.length) staff.push("Owner");
  setSetting_("KAPASITAS_SLOT",cap);setSetting_("DURASI_SLOT_MENIT",slot);
  setSetting_("ALARM_BARU_MENIT",alarmBaru);setSetting_("ALARM_DIPROSES_MENIT",alarmProses);setSetting_("ALARM_SIAP_DIAMBIL_MENIT",alarmSiap);setSetting_("DAFTAR_PETUGAS",staff.join(" | "));
  clearCashierMasterCache_();
  log_("PENGATURAN OWNER","-","Kapasitas, batas alarm tiap status, dan daftar petugas diperbarui");
  return getConfig_();
}
function saveOperationalSettings(payload) {
  const cap=Math.max(1,Math.floor(Number(payload.capacity)||5));
  const slot=Number(payload.slotMinutes);
  const alarmBaru=Math.max(1,Math.floor(Number(payload.alertBaruMinutes)||10));
  const alarmProses=Math.max(1,Math.floor(Number(payload.alertProsesMinutes)||30));
  const alarmSiap=Math.max(1,Math.floor(Number(payload.alertSiapMinutes)||15));
  if (![15,30,60].includes(slot)) throw new Error("Durasi slot harus 15, 30, atau 60 menit.");
  setSetting_("KAPASITAS_SLOT",cap);setSetting_("DURASI_SLOT_MENIT",slot);
  setSetting_("ALARM_BARU_MENIT",alarmBaru);setSetting_("ALARM_DIPROSES_MENIT",alarmProses);setSetting_("ALARM_SIAP_DIAMBIL_MENIT",alarmSiap);
  log_("PENGATURAN OPERASIONAL","-","Kapasitas slot dan batas alarm diperbarui");
  return getConfig_();
}
function saveStaffSettings(staff) {
  const names=(staff||[]).map(x=>String(x).trim()).filter(Boolean);
  if(!names.length) throw new Error("Minimal satu nama petugas harus tersedia.");
  const unique=[...new Set(names)];
  setSetting_("DAFTAR_PETUGAS",unique.join(" | "));
  clearCashierMasterCache_();
  log_("DAFTAR PETUGAS DIPERBARUI","-",unique.join(", "));
  return unique;
}
function saveMenuItem(payload,ownerToken) {
  assertOwnerSession_(ownerToken);
  const sh=getDb_().getSheetByName("MENU");
  const sku=String(payload.sku||"").trim();
  const name=String(payload.name||"").trim().toUpperCase();
  const price=Number(payload.price);
  const category=String(payload.category||"Lainnya").trim().toUpperCase();
  const status=String(payload.status||"AKTIF").toUpperCase();
  if(!name || !Number.isFinite(price) || price<0) throw new Error("Nama dan harga produk wajib valid.");
  if(!["AKTIF","NONAKTIF"].includes(status)) throw new Error("Status menu tidak valid.");
  if(sku){
    const row=findRow_(sh,"SKU",sku);if(!row) throw new Error("SKU produk tidak ditemukan.");
    setCellByHeader_(sh,row,"NAMA",name);setCellByHeader_(sh,row,"HARGA",price);
    setCellByHeader_(sh,row,"KATEGORI",category);setCellByHeader_(sh,row,"STATUS",status);
  } else {
    const newSku="DSM"+Utilities.getUuid().replace(/-/g,"").slice(0,7).toUpperCase();
    appendObject_("MENU",{SKU:newSku,NAMA:name,HARGA:price,KATEGORI:category,STATUS:status});
  }
  log_("MENU DIPERBARUI",sku||name,status+" · "+price);
  clearCashierMasterCache_();
  return true;
}


// ===== PAKET SURPRISE: jadwal H-1, pesanan terjadwal, hak berkurang saat SELESAI =====
function findSurpriseRights(phone) {
  const q=normalizePhoneKey_(phone);
  if(q.length<8) throw new Error("Masukkan nomor WhatsApp yang valid.");
  const rows=readObjects_(getDb_().getSheetByName("HAK_SURPRISE"));
  return rows.filter(x=>{
    const p=normalizePhoneKey_(x.NO_TELEPON);
    return p===q || p.endsWith(q) || q.endsWith(p);
  }).filter(x=>Number(x.SISA_HAK||0)>0 && String(x.STATUS||"AKTIF").toUpperCase()==="AKTIF")
    .map(x=>({idHak:x.ID_HAK,nama:x.NAMA_PELANGGAN,phone:x.NO_TELEPON,sku:x.SKU,namaMenu:x.NAMA_MENU||x.NAMA_PRODUK,sisa:Number(x.SISA_HAK),namaPromo:x.NAMA_PROMO||x.NAMA_PAKET||"Paket Surprise"}));
}function scheduleSurprisePickup(payload) {
  const lock=LockService.getScriptLock(); lock.waitLock(20000);
  try {
    if(!payload) throw new Error("Data pengambilan belum lengkap.");
    const hakSh=getDb_().getSheetByName("HAK_SURPRISE"), hakRow=findRow_(hakSh,"ID_HAK",payload.idHak);
    if(!hakRow) throw new Error("Hak Surprise tidak ditemukan.");
    const hak=readObjects_(hakSh).find(x=>String(x.ID_HAK)===String(payload.idHak));
    const qty=Math.floor(Number(payload.qty)); if(!Number.isFinite(qty)||qty<1||qty>Number(hak.SISA_HAK||0)) throw new Error("Jumlah melebihi sisa hak pelanggan.");
    const date=String(payload.date||""), time=String(payload.time||"");
    if(!/^\d{4}-\d{2}-\d{2}$/.test(date)||!/^([01]\d|2[0-3]):[0-5]\d$/.test(time)) throw new Error("Tanggal dan jam pengambilan wajib diisi.");
    // Aturan H-1 berdasarkan tanggal kalender Asia/Jakarta, bukan durasi 24 jam.
    // Contoh: hari ini 11 Desember, semua jam pada 12 Desember sudah memenuhi H-1.
    const now = new Date();
    const today=Utilities.formatDate(now,TZ,"yyyy-MM-dd");
    if(date<=today) throw new Error("Pengambilan Paket Surprise wajib dijadwalkan paling cepat besok (H-1).");
    lock.waitLock(20000); lockAcquired = true;
        const id=nextOrderId_(), txSh=getDb_().getSheetByName("TRANSAKSI"), detailSh=getDb_().getSheetByName("DETAIL_TRANSAKSI");
    const customer=String(hak.NAMA_PELANGGAN||"Pelanggan Surprise"), phone=String(hak.WHATSAPP||hak.NO_TELEPON||"");
    const tx={ID_TRANSAKSI:id,WAKTU:now,JENIS:"SURPRISE",PLATFORM:"KASIR",KODE_PESANAN:id,NAMA_PELANGGAN:customer,NO_TELEPON:phone,SUBTOTAL:0,DISKON:0,TOTAL:0,METODE_BAYAR:"HAK SURPRISE",STATUS_BAYAR:"SUDAH DIBAYAR",STATUS_PESANAN:"TERJADWAL",CATATAN:"PENGAMBILAN SURPRISE · HAK "+hak.ID_HAK,DIBUAT_OLEH:String(payload.staff||"Kasir"),TANGGAL_AMBIL:date,WAKTU_AMBIL:time,MODE_PENGERJAAN:"TERJADWAL",UANG_DITERIMA:0,KEMBALIAN:0};
    const th=txSh.getRange(1,1,1,txSh.getLastColumn()).getValues()[0].map(String); txSh.appendRow(th.map(h=>tx[h]!==undefined?tx[h]:""));
    const item={ID_DETAIL:id+"-1",ID_TRANSAKSI:id,SKU:hak.SKU,NAMA_PRODUK:hak.NAMA_MENU||hak.NAMA_PRODUK,HARGA:0,QTY:qty,CATATAN:"PENGAMBILAN PAKET SURPRISE",TOTAL_BARIS:0};
    const dh=detailSh.getRange(1,1,1,detailSh.getLastColumn()).getValues()[0].map(String); detailSh.appendRow(dh.map(h=>item[h]!==undefined?item[h]:""));
    appendObject_("RIWAYAT_PENGAMBILAN",{ID_PENGAMBILAN:"AMB-"+Utilities.getUuid().slice(0,8).toUpperCase(),ID_HAK:hak.ID_HAK,NO_TELEPON:phone,NAMA_PELANGGAN:customer,SKU:hak.SKU,NAMA_MENU:hak.NAMA_MENU||hak.NAMA_PRODUK,QTY_DIMINTA:qty,TANGGAL_AMBIL:date,WAKTU_AMBIL:time,STATUS:"TERJADWAL",DIKONFIRMASI_OLEH:String(payload.staff||"Kasir"),DIBUAT_PADA:now,PETUGAS:String(payload.staff||"Kasir"),ID_TRANSAKSI:id,CATATAN:"WA H-1"});
    log_("JADWAL SURPRISE DIBUAT",id,customer+" · "+qty+" · "+date+" "+time);
    return {ok:true,id:id,message:"Pengambilan masuk Pesanan Terjadwal."};
  } finally {lock.releaseLock();}
}
function completeSurprisePickupForOrder_(orderId,when) {
  const sh=getDb_().getSheetByName("RIWAYAT_PENGAMBILAN");
  const rows=readObjects_(sh).filter(x=>String(x.ID_TRANSAKSI)===String(orderId));
  rows.forEach(p=>{
    if(String(p.STATUS||"").toUpperCase()==="SELESAI") return;
    let hakSh=getDb_().getSheetByName("HAK_SURPRISE"), row=findRow_(hakSh,"ID_HAK",p.ID_HAK);
    if(!row){hakSh=getDb_().getSheetByName("HAK_PROMO");row=findRow_(hakSh,"ID_HAK",p.ID_HAK);}
    if(!row) throw new Error("Hak promo terkait tidak ditemukan; transaksi tidak dapat diselesaikan.");
    const sisa=Number(getCellByHeader_(hakSh,row,"SISA_HAK"))||0, qty=Number(p.QTY_DIMINTA)||0;
    if(qty>sisa) throw new Error("Sisa hak tidak mencukupi untuk menyelesaikan pengambilan.");
    setCellByHeader_(hakSh,row,"QTY_TERPAKAI",(Number(getCellByHeader_(hakSh,row,"QTY_TERPAKAI"))||0)+qty);
    setCellByHeader_(hakSh,row,"SISA_HAK",sisa-qty);
    if(sisa-qty<=0) setCellByHeader_(hakSh,row,"STATUS","HABIS");
    const pr=findRow_(sh,"ID_PENGAMBILAN",p.ID_PENGAMBILAN);
    if(pr){setCellByHeader_(sh,pr,"STATUS","SELESAI");setCellByHeader_(sh,pr,"WAKTU_SELESAI",when);setCellByHeader_(sh,pr,"WAKTU_DISERAHKAN",when);}
  });
}

// Android Owner: laporan berdasarkan rentang tanggal, membaca seluruh transaksi pada rentang.
function getOwnerReport(ownerToken, startDate, endDate) {
  assertOwnerSession_(ownerToken);
  const start = String(startDate || "").trim();
  const end = String(endDate || "").trim();
  if (!/^\d{4}-\d{2}-\d{2}$/.test(start) || !/^\d{4}-\d{2}-\d{2}$/.test(end) || start > end) {
    throw new Error("Rentang tanggal laporan tidak valid.");
  }
  const sh = getDb_().getSheetByName("TRANSAKSI");
  const rows = readObjects_(sh).filter(o => {
    const d = String(o.WAKTU || "").slice(0, 10);
    return d >= start && d <= end;
  });
  const paid = rows.filter(o => String(o.STATUS_BAYAR || "").toUpperCase() === "SUDAH DIBAYAR");
  const revenue = paid.reduce((sum, o) => sum + (Number(o.TOTAL) || 0), 0);
  const counts = {};
  rows.forEach(o => {
    const status = String(o.STATUS_PESANAN || "TIDAK DIKETAHUI").toUpperCase();
    counts[status] = (counts[status] || 0) + 1;
  });
  return {start: start, end: end, transactionCount: rows.length, paidCount: paid.length, revenue: revenue, statusCounts: counts, orders: rows};
}

function ownerGetPromoRights(token) {
  assertOwnerSession_(token);
  const ss=getDb_(), groups={};
  [["HAK_PROMO","KEEP"],["HAK_SURPRISE","SURPRISE"]].forEach(pair=>{
    const sh=ss.getSheetByName(pair[0]);
    if(!sh) return;
    readObjects_(sh).forEach(x=>{
      const id=String(x.ID_PEMBELIAN||"");
      if(!id) return;
      const key=pair[1]+":"+id;
      if(!groups[key]) groups[key]={
        idPembelian:id,jenisHak:pair[1],nama:x.NAMA_PELANGGAN,
        phone:x.NO_TELEPON||x.WHATSAPP,namaPromo:x.NAMA_PROMO||x.NAMA_PAKET||"PROMO",
        kodePromo:x.KODE_PROMO||"",dibuatPada:x.DIBUAT_PADA||"",
        items:[],sisa:0,status:"HABIS"
      };
      const sisa=Number(x.SISA_HAK)||0;
      groups[key].sisa+=sisa;
      if(sisa>0) groups[key].status="AKTIF";
      groups[key].items.push({
        namaMenu:x.NAMA_MENU||x.NAMA_PRODUK,
        qtyAwal:Number(x.QTY_AWAL)||0,
        terpakai:Number(x.QTY_TERPAKAI)||0,sisa:sisa
      });
    });
  });
  return Object.keys(groups).map(k=>groups[k])
    .sort((a,b)=>String(b.dibuatPada).localeCompare(String(a.dibuatPada)));
}

function findAllPromoRights(phone) {
  const q=normalizePhoneKey_(phone);
  if(q.length<8) throw new Error("Masukkan nomor WhatsApp minimal 8 angka.");
  const ss=getDb_(), out=[];
  const s=ss.getSheetByName("HAK_SURPRISE");
  if(s) readObjects_(s).filter(x=>{
    const p=normalizePhoneKey_(x.NO_TELEPON);
    return (p===q||p.endsWith(q)||q.endsWith(p)) && Number(x.SISA_HAK||0)>0 && String(x.STATUS||"AKTIF").toUpperCase()==="AKTIF";
  }).forEach(x=>out.push({idHak:x.ID_HAK,idPembelian:x.ID_PEMBELIAN,jenisHak:"SURPRISE",nama:x.NAMA_PELANGGAN,phone:x.NO_TELEPON,namaPromo:x.NAMA_PROMO||"Paket Surprise",namaMenu:x.NAMA_MENU||x.NAMA_PRODUK,qtyAwal:Number(x.QTY_AWAL)||0,terpakai:Number(x.QTY_TERPAKAI)||0,sisa:Number(x.SISA_HAK)||0}));
  const psh=ss.getSheetByName("HAK_PROMO");
  if(psh) readObjects_(psh).filter(x=>{
    const p=normalizePhoneKey_(x.NO_TELEPON);
    return (p===q||p.endsWith(q)||q.endsWith(p)) && Number(x.SISA_HAK||0)>0 && String(x.STATUS||"").toUpperCase()==="AKTIF";
  }).forEach(x=>out.push({idHak:x.ID_HAK,idPembelian:x.ID_PEMBELIAN,jenisHak:"KEEP",nama:x.NAMA_PELANGGAN,phone:x.NO_TELEPON,namaPromo:x.NAMA_PROMO||"Promo KEEP",namaMenu:x.NAMA_MENU,qtyAwal:Number(x.QTY_AWAL)||0,terpakai:Number(x.QTY_TERPAKAI)||0,sisa:Number(x.SISA_HAK)||0}));
  return out;
}

function schedulePromoPickup(payload) {
  payload=payload||{};
  const lock=LockService.getScriptLock(); lock.waitLock(20000);
  try {
    const ss=getDb_(), idHak=String(payload.idHak||"");
    if(!idHak) throw new Error("Pilih hak promo yang akan diambil.");
    let sh=null, jenis="KEEP", hak=null, row=0;
    [["HAK_PROMO","KEEP"],["HAK_SURPRISE","SURPRISE"]].some(pair=>{
      const candidate=ss.getSheetByName(pair[0]);
      const r=candidate?findRow_(candidate,"ID_HAK",idHak):0;
      if(r){sh=candidate;jenis=pair[1];row=r;return true;}
      return false;
    });
    if(!row) throw new Error("Hak promo tidak ditemukan.");
    hak=readObjects_(sh).find(x=>String(x.ID_HAK)===idHak);
    if(!hak||String(hak.STATUS||"").toUpperCase()!=="AKTIF"||Number(hak.SISA_HAK||0)<1)
      throw new Error("Hak promo sudah habis atau tidak aktif.");
    const history=ss.getSheetByName("RIWAYAT_PENGAMBILAN");
    const pending=history&&readObjects_(history).some(x=>
      String(x.ID_HAK)===idHak && String(x.STATUS||"").toUpperCase()==="TERJADWAL");
    if(pending) throw new Error("Hak promo ini sudah memiliki jadwal pengambilan yang belum selesai.");
    const qty=Math.floor(Number(payload.qty));
    if(!Number.isFinite(qty)||qty<1||qty>Number(hak.SISA_HAK||0))
      throw new Error("Jumlah melebihi sisa hak pelanggan.");
    const date=String(payload.date||""), time=String(payload.time||"");
    if(!/^\d{4}-\d{2}-\d{2}$/.test(date)||!/^([01]\d|2[0-3]):[0-5]\d$/.test(time))
      throw new Error("Tanggal dan jam pengambilan wajib diisi.");
    const today=Utilities.formatDate(new Date(),TZ,"yyyy-MM-dd");
    if(date<=today) throw new Error("Semua pengambilan hak promo wajib dijadwalkan paling cepat besok (H-1).");
    const now=new Date(), id=nextOrderId_();
    const customer=String(hak.NAMA_PELANGGAN||"PELANGGAN").trim().toUpperCase();
    const phone=normalizePhoneForStorage_(hak.NO_TELEPON||hak.WHATSAPP||"");
    const tx={
      ID_TRANSAKSI:id,WAKTU:now,JENIS:jenis,PLATFORM:"KASIR CARI HAK",KODE_PESANAN:id,
      NAMA_PELANGGAN:customer,NO_TELEPON:phone,SUBTOTAL:0,DISKON:0,TOTAL:0,
      METODE_BAYAR:"HAK "+jenis,STATUS_BAYAR:"SUDAH DIBAYAR",STATUS_PESANAN:"TERJADWAL",
      CATATAN:"PENGAMBILAN HAK "+jenis+" · "+(hak.NAMA_PROMO||hak.NAMA_PAKET||"PROMO"),
      DIBUAT_OLEH:String(payload.staff||"Kasir"),TANGGAL_AMBIL:date,WAKTU_AMBIL:time,
      MODE_PENGERJAAN:"TERJADWAL_HAK_PROMO",UANG_DITERIMA:0,KEMBALIAN:0,
      KODE_PROMO:hak.KODE_PROMO||"",NAMA_PROMO:hak.NAMA_PROMO||hak.NAMA_PAKET||""
    };
    const txSh=ss.getSheetByName("TRANSAKSI"); formatPhoneColumnAsText_(txSh);
    const txHeaders=txSh.getRange(1,1,1,txSh.getLastColumn()).getValues()[0].map(String);
    txSh.appendRow(txHeaders.map(h=>tx[h]!==undefined?tx[h]:""));
    const detailSh=ss.getSheetByName("DETAIL_TRANSAKSI");
    const detail={
      ID_DETAIL:id+"-1",ID_TRANSAKSI:id,SKU:hak.SKU,
      NAMA_PRODUK:hak.NAMA_MENU||hak.NAMA_PRODUK,HARGA:0,QTY:qty,
      CATATAN:"PENGAMBILAN HAK "+jenis,TOTAL_BARIS:0
    };
    const detailHeaders=detailSh.getRange(1,1,1,detailSh.getLastColumn()).getValues()[0].map(String);
    detailSh.appendRow(detailHeaders.map(h=>detail[h]!==undefined?detail[h]:""));
    const pickupId="AMB-"+Utilities.getUuid().slice(0,8).toUpperCase();
    appendObject_("RIWAYAT_PENGAMBILAN",{
      ID_PENGAMBILAN:pickupId,ID_HAK:idHak,NO_TELEPON:phone,NAMA_PELANGGAN:customer,
      SKU:hak.SKU,NAMA_MENU:hak.NAMA_MENU||hak.NAMA_PRODUK,QTY_DIMINTA:qty,
      TANGGAL_AMBIL:date,WAKTU_AMBIL:time,STATUS:"TERJADWAL",
      DIKONFIRMASI_OLEH:String(payload.staff||"Kasir"),DIBUAT_PADA:now,
      PETUGAS:String(payload.staff||"Kasir"),ID_TRANSAKSI:id,CATATAN:jenis+" H-1"
    });
    log_("JADWAL HAK "+jenis+" DIBUAT",id,customer+" · "+qty+" · "+date+" "+time);
    return {ok:true,id:id,message:"Pengambilan hak "+jenis+" masuk Pesanan Terjadwal."};
  } finally { if (lockAcquired) lock.releaseLock(); }
}
