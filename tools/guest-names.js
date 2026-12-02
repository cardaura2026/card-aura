/* Card Aura guest-name rules.
   A named invitation must name a real person or household. Names made only of
   generic words ("Aap", "You and your family", "Respected guest") are refused,
   because one such link could be forwarded to many people.
   Used by the website on upload; the same rule will be enforced by the database. */
(function(root){
"use strict";
// Every word here is generic on its own. A name is refused when ALL its words are in this set.
var GENERIC=("aap ap app aapka apka aapki apki aapke apke aap'ka sab sb sabhi sub sbhi saray sare saaray tamam tamaam "+
 "you u ya your ur yours yourself yourselves youre all everyone everybody anyone someone y'all yall "+
 "and n & + with w/ along plus or aur o ke ki ka kay key ky k sath saath sath' ham hum hamare "+
 "family families fam famly familly fmly ghar gharwale gharwalay gharwalon walay wale wali waly "+
 "ahl ahle ahl-e ahal ahle-khana khana khanah members member household home house "+
 "guest guests mehman mehmaan mehmanan dear respected respectable honourable honorable honoured honored "+
 "esteemed beloved kind sir sirs madam madame maam ma'am mr mrs ms miss mister mr. mrs. ms. "+
 "uncle uncles aunty aunties auntie aunt bhai bhaijan bhai-jaan behn behen bahen baji apa ji jee "+
 "sahab sahib saab sahiba sahiban begum janab jnab mohtaram muhtaram mohtarma muhtarma "+
 "friend friends dost doston dostain relatives rishtedar rishtedaar cousins people log logon "+
 "the a an of to for dear's invitee invitees dr doctor prof professor engr eng hon "+
 "آپ اپ سب سبھی تمام اور کے کی کا ساتھ مع فیملی فیملیز گھر گھروالے گھر والے والے اہل اہلِ خانہ خانہ "+
 "مہمان مہمانان محترم محترمہ جناب صاحب صاحبہ بیگم انکل آنٹی بھائی بہن باجی جی دوست احباب عزیز رشتہ دار لوگ").split(/\s+/);
var G={};GENERIC.forEach(function(w){norm(w).split(" ").forEach(function(x){if(x&&x!=="&")G[x]=1})});
function norm(s){return String(s==null?"":s).normalize("NFKC").toLowerCase()
 .replace(/[‌‍ً-ٟ]/g,"")          // zero-width joiners, Arabic diacritics
 .replace(/&/g," & ").replace(/[.,;:!?'"()\[\]{}\/\\|_*~`^-]+/g," ")
 .replace(/\s+/g," ").trim()}
function words(s){return norm(s).split(" ").filter(Boolean)}
// Returns null when the name is fine, or a reason string.
function checkName(name){var w=words(name);var letters=norm(name).replace(/[^\p{L}]/gu,"");
 if(!w.length)return "Add a guest name";
 if(letters.length<2)return "Name is too short";
 if(/^\d+$/.test(norm(name).replace(/\s/g,"")))return "Use a name, not a number";
 if(w.every(function(x){return G[x]||G[x.replace(/s$/,"")]||x==="&"||x==="+"}))return "Generic names like “Aap” or “You and your family” aren't allowed. Write the guest's or household's name.";
 return null}
// Checks a whole list. Returns [{row, name, error}] with duplicates flagged.
function checkList(names){var seen={};return names.map(function(n,i){var e=checkName(n);var k=words(n).join(" ");
 if(!e){if(seen[k]!=null)e="Same name as row "+(seen[k]+1)+". Each guest needs their own name.";else seen[k]=i}
 return{row:i+1,name:String(n==null?"":n).trim(),error:e}})}
var api={checkName:checkName,checkList:checkList,normalize:norm,generic:GENERIC.filter(Boolean)};
if(typeof module!=="undefined"&&module.exports)module.exports=api;else root.GuestNames=api;
})(this);
