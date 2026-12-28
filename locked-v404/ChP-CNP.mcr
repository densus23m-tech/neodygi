COMMENT : Revisi= 28 Des 2026 (KENONAKTIF dormancy)
GOTO : CLEAR
LABEL : ___START
IF WINDOW EXISTS : *id_PB* : 0
SWITCH TO WINDOW : *id_PB* : 0
MOVE WINDOW : *id_PB* : 0 : 1 : 0 : 0 : 0 : 0
DELAY : 550
COPY FILE : C:\Ssc\X : C:\Ssc\COPYID
GOTO : ExcelWindow
ELSE
IF FILE EXISTS : C:\ID\id_PB.xlsx
OPEN FILE : Excel : C:\ID\id_PB.xlsx : 0
DELAY : 3000
GOTO : ___START
ENDIF
ENDIF
SET CLIPBOARD : STOP : 0 : 
GOTO : PageLogout
LABEL : ChromeOpen
IF CLIPBOARD EQUALS :  : 0 : 3
GOTO : PageLogout
ENDIF
IF CLIPBOARD EQUALS : {#crlf#} : 0 : 0
GOTO : PageLogout
ENDIF
OPEN FILE : Chrome.exe : https://www.pointblank.id/login/form : 0
DELAY : 2000
IF FILE EXISTS : C:\Ssc\LOGIN
DELETE FILE : C:\Ssc\LOGIN
ENDIF
IF WINDOW EXISTS : Chrome : 0
GOTO : PageLogin
ENDIF
GOTO : ChromeClose
LABEL : PageLogin
SWITCH TO WINDOW : *POINT BLANK* : 0
MOVE WINDOW : *POINT BLANK* : 0 : 1 : 0 : 0 : 0 : 0
COMMENT : wb === silang restore pages
REPEAT : 10 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk12AAAAAAAAADYAAAAoAAAABAAAAAQAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAhIB9/2hjX/+Df3z/g398//X19f+EgH3/aGNf/2hjX//19fX/g398/2hjX/9oY1//g398/2hjX/+EgH3/hIB9/w== : 1 : 0 : 0 : 
Mouse : 0 : 0 : Click : 0 : 1 : 0
DELAY : 50
Mouse : C400 : C300 : Wheel : 0 : 0 : 0
ENDIF
DELAY : 500
IF IMAGE : Qk3eAAAAAAAAADYAAAAoAAAABgAAAAcAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAmZmZ/5mZmf8KCgr/CgoK/woKCv8KCgr/mZmZ/5mZmf8KCgr/CgoK/woKCv8KCgr/mZmZ/5mZmf8KCgr/CgoK/woKCv8KCgr/mZmZ/5mZmf8KCgr/CgoK/woKCv8KCgr/mZmZ/5mZmf8tLS3/CgoK/woKCv8KCgr/eHh4/5mZmf+ZmZn/mZmZ/5mZmf+ZmZn/Nzc3/3Fxcf+SkpL/mZmZ/5mZmf+ZmZn/ : 0 : 0 : 0 : 
EXIT LOOP
ELSE
IF IMAGE : Qk3WAAAAAAAAADYAAAAoAAAABQAAAAgAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAXrMt/16zLf98wVX/fMFV/16zLf9esy3/fMFV//b68//2+vP/fMFV/5vQfP/////////////////2+vP/////////////////////////////////////////////////////////////////wuKw/+Hx1////////////8LisP9esy3/aLg6/+Hx1//C4rD/XrMt/16zLf9esy3/aLg6/w== : 0 : 0 : 0 : 
EXIT LOOP
ELSE
DELAY : 2000
ENDIF
ENDIF
COMMENT : pb === Don't show again today
IF IMAGE : Qk1WAQAAAAAAADYAAAAoAAAAGAAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAgZTG//Tdsf/08/H/3vPx/2x/sf/JlGn/9PPx/4Gy2/9samn/3rJ+//Tz8f+03fH/gWp+//Tdsf/08/H/gbLb/5Zqaf/088b/9PPx/8nz8f9sapP/9MiT//Tz8f9slMb/bJTG/2xqaf9samn/bGpp/7R/af/089v/9PPx/4Gy2/+0f2n/gbLG/2xqaf9samn/3rJ+//Tz8f/08/H/9PPx/4Gy2/9samn/bGpp/2xqaf9samn/9MiT//Tz8f9slMb/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx/8nz8f9sapP/9MiT//Tz8f/08/H/ : 0 : 0 : 0 : 
Mouse : 1230 : 120 : Click : 0 : 0 : 0
DELAY : 550
ENDIF
ENDREPEAT
COMMENT : pb === fill id pb-20240325
REPEAT : 50 : 0 : 0 :  : 0 : 0
IF PIXEL FOUND : 16777215 : 0 : 1 : 452 : 493 : 496 : 495
IF PIXEL FOUND : 8900607 : 0 : 1 : 452 : 890 : 494 : 890
EXIT LOOP
ENDIF
ENDIF
IF WINDOW EXISTS : *Not Found* : 0
GOTO : PageLogout
ENDIF
COMMENT : pb === logout button--20250501
IF IMAGE : Qk2uAAAAAAAAADYAAAAoAAAAAwAAAAoAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAAAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//BQSm/wAA//8AAP//CAZ7/wAA//8AAP//AQHw/wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD5/wAA//8AAP// : 0 : 30 : 0 : 
GOTO : PageLogout
ENDIF
DELAY : 500
ENDREPEAT
MOVE WINDOW : *POINT BLANK* : 0 : 1 : 0 : 0 : 0 : 0
DELAY : 300
COMMENT : pb === fill id pb-20240325
IF PIXEL FOUND : 16777215 : 0 : 1 : 452 : 493 : 496 : 495
IF PIXEL FOUND : 8900607 : 0 : 1 : 452 : 890 : 494 : 890
GOTO : ___ID
ENDIF
ENDIF
DELAY : 3000
COMMENT : pb === fill id pb-20240325
IF PIXEL FOUND : 16777215 : 0 : 1 : 452 : 493 : 496 : 495
IF PIXEL FOUND : 8900607 : 0 : 1 : 452 : 890 : 494 : 890
Mouse : 700 : 584 : Click : 0 : 0 : 0
DELAY : 150
Keyboard : ShiftLeft : KeyDown
DELAY : 50
Keyboard : Tab : KeyPress
Keyboard : ShiftLeft : KeyUp
DELAY : 150
LABEL : ___ID
Mouse : 700 : 484 : Click : 0 : 0 : 0
DELAY : 100
Mouse : 0 : 0 : Click : 0 : 1 : 0
DELAY : 100
PASTE
DELAY : 250
IF FILE EXISTS : C:\*PWAS*
SET CLIPBOARD : Password123 : 0 : `
GOTO : Copy_PW
ENDIF
COPY FILE : C:\Ssc\X : C:\Ssc\COPYPW
GOTO : ExcelWindow
LABEL : Copy_PW
SWITCH TO WINDOW : *POINT BLANK* : 0
DELAY : 250
Keyboard : Tab : KeyPress
DELAY : 100
PASTE
IF IMAGE : Qk2aAAAAAAAAADYAAAAoAAAABQAAAAUAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAH4L2/x+C9v8fgvb/H4L2/x+C9v8fgvb/H4L2/x+C9v8fgvb/H4L2/x+C9v8fgvb/H4L2/x+C9v8fgvb/H4L2/x+C9v8fgvb/H4L2/x+C9v8fgvb/H4L2/x+C9v8fgvb/H4L2/w== : 0 : 0 : 0 : 
Keyboard : Tab : KeyPress
Keyboard : Tab : KeyPress
DELAY : 100
Keyboard : Space : KeyPress
DELAY : 1000
Keyboard : Tab : KeyPress
DELAY : 100
Keyboard : Tab : KeyPress
DELAY : 100
Keyboard : Tab : KeyPress
DELAY : 100
Keyboard : Tab : KeyPress
DELAY : 100
REPEAT : 5 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk3WAAAAAAAAADYAAAAoAAAABQAAAAgAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAXrMt/16zLf98wVX/fMFV/16zLf9esy3/fMFV//b68//2+vP/fMFV/5vQfP/////////////////2+vP/////////////////////////////////////////////////////////////////wuKw/+Hx1////////////8LisP9esy3/aLg6/+Hx1//C4rD/XrMt/16zLf9esy3/aLg6/w== : 0 : 0 : 0 : 
EXIT LOOP
ENDIF
DELAY : 550
ENDREPEAT
ELSE
IF FILE EXISTS : C:\Ssc\NOCF
DELETE FILE : C:\Ssc\NOCF
ELSE
CLOSE WINDOW : *Chrome* : 0
COPY FILE : C:\Ssc\X : C:\Ssc\NOCF
COPY FILE : C:\Ssc\X : C:\Ssc\COPYID
GOTO : ExcelWindow
ENDIF
ENDIF
DELAY : 100
Keyboard : Enter : KeyPress
COMMENT : pb === password filled ***** 20240325
IF IMAGE : Qk2OAAAAAAAAADYAAAAoAAAACwAAAAIAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA/898///Ph/+bqX7/Qzkv//OkP///z4f/+c+H/0J1Zf9BOC3//7JO///Ph///xWP/+c+H/3KNbv9DOC//1Xov///Pe//hyof/QU9L/0E4Lf/nkDr//8+B/w== : 1 : 2 : 0 : 
GOTO : Isi_PW_Enter
ENDIF
IF IMAGE : Qk2WAAAAAAAAADYAAAAoAAAADAAAAAIAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA///y//////+b0/j/Qzkv//PNiv//////+f///0KV0f9BOC3//9+v///////m//////LR//n///9ytN7/Qzgv/9WhSf////H/4fj//0FpsP9BOC3/57l7////+P/I6/// : 1 : 2 : 0 : 
LABEL : Isi_PW_Enter
Mouse : 0 : 0 : Click : 0 : 1 : 0
DELAY : 150
Mouse : 692 : 586 : Click : 0 : 0 : 0
DELAY : 1500
ENDIF
DELAY : 500
GOTO : LoginCheck
ENDIF
ENDIF
GOTO : ChromeClose
LABEL : LoginCheck
COMMENT : pb === Don't show again today
REPEAT : 20 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk1WAQAAAAAAADYAAAAoAAAAGAAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAgZTG//Tdsf/08/H/3vPx/2x/sf/JlGn/9PPx/4Gy2/9samn/3rJ+//Tz8f+03fH/gWp+//Tdsf/08/H/gbLb/5Zqaf/088b/9PPx/8nz8f9sapP/9MiT//Tz8f9slMb/bJTG/2xqaf9samn/bGpp/7R/af/089v/9PPx/4Gy2/+0f2n/gbLG/2xqaf9samn/3rJ+//Tz8f/08/H/9PPx/4Gy2/9samn/bGpp/2xqaf9samn/9MiT//Tz8f9slMb/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx/8nz8f9sapP/9MiT//Tz8f/08/H/ : 0 : 0 : 0 : 
Mouse : 1230 : 120 : LeftButtonDown : 0 : 0 : 0
DELAY : 200
Mouse : 0 : 0 : LeftButtonUp : 0 : 1 : 0
DELAY : 1000
ENDIF
COMMENT : wb === data login tidak sesuai
IF IMAGE : Qk0mAQAAAAAAADYAAAAoAAAAFAAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAArOr//yQhXv8kISD/gyEg////zv+Dzv//rF8g////6v//////z////4Mhgf///87/6v///yRfq/8kISD/JCEg/yQhIP//zoH/rOr//6xfXv9hIYH//+qr/////////////////4PO//+sXyD////q///////P////gyGB////zv//////////////////////JILO///Ogf+s6v//rF9e/4Mhgf///87//////4PO////zoH/g87//6xfIP///+r//////8////+DIYH////O/////////////////+r///8kX6v//86B/6zq//+sX17/ : 1 : 0 : 0 : 
LABEL : LoginError
COPY FILE : C:\Ssc\X : C:\Ssc\ERROR
GOTO : ExcelWindow
ENDIF
IF IMAGE : Qk06AQAAAAAAADYAAAAoAAAADQAAAAUAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAz4Ig/+r///9hX6v//+qr//////+Dzv//rF8g////6v////////////////+Dzv//z4Ig/8+CIP/q////YV+r///qq///////g87//6xfIP///+r/////////////////g87//8+CIP/qq17/6v///2Ffq///6qv//////+r///8kX6v/6qte/////////////////4PO//9hISD//////2Gr6v8kISD/JCEg/yQhIP//zoH/z////yQhgf8kISD/JCEg/8+CIP+Dzv//rIIg///////q////YV+r///qq///////////////////////////////////////g87//8+CIP8= : 0 : 0 : 0 : 
Keyboard : Space : KeyPress
CLOSE WINDOW : *Chrome* : 0
COPY FILE : C:\Ssc\X : C:\Ssc\COPYID
GOTO : ExcelWindow
ENDIF
COMMENT : ab === dormancy (Akun Kenonaktif)
IF IMAGE : Qk0WBQAAAAAAADYAAAAoAAAANAAAAAYAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAbJTG/7R/af/089v/9PPx/2yUxv9samn/9MiT//Tz8f9slMb/tH9p//Tz2//08/H/gbLb/5Zqaf/088b/tN3x/4Fqfv/03bH/9PPx//Tz8f/J8/H/bGqT//TIk//08/H/3vPx/2x/sf/esn7/9PPx//Tz8f+Bstv/tH9p//Tz2/9slMb/yZRp//Tz8f/08/H/bJTG/2xqaf/0yJP/yfPx/2xqk//0yJP/9PPx//Tz8f+WyPH/lmpp//Tzxv+03fH/bGp+//TIk//08/H/3vPx/2xqk//0yJP/9PPx//Tz8f/J8/H/bGqT//TIk/+03fH/gWp+//Tdsf/08/H/9PPx/8nz8f9sapP/9MiT/7Td8f+Ban7/9N2x//Tz8f/08/H/yfPx/2xqk//0yJP/9PPx/97z8f9sf7H/3rJ+//Tz8f/08/H/gbLb/7R/af/e89v/bH+x/96yfv/08/H/9PPx/8nz8f9sapP/9MiT/8nz8f9sapP/9MiT//Tz8f/08/H/lsjx/5Zqaf/088b/bJTG/8mUaf/08/H/9PPx//Tz8f+Ban7/9N2x//Tz8f/08/H/yfPx/2xqk//0yJP/lsjx/5Zqaf/088b/9PPx//Tz8f/08/H/bJTG/96yfv+03fH/gWp+//Tdsf/08/H/9PPx/8nz8f9sapP/9MiT//Tz8f/e8/H/bH+x/96yfv/08/H/9PPx/4Gy2/+0f2n/9PPb/4Gy2/9samn/9MiT//Tz8f/J8/H/bGqT//TIk//J8/H/bGqT//TIk//08/H/9PPx/5bI8f+Wamn/3vPG/2x/sf/esn7/9PPx//Tz8f/08/H/gWp+//Tdsf/08/H/9PPx/8nz8f9sapP/9MiT/5bI8f+Wamn/9PPG//Tz8f/08/H/9PPx/2yUxv/esn7/tN3x/4Fqfv/03bH/9PPx//Tz8f/J8/H/bGqT//TIk//08/H/3vPx/2x/sf/esn7/9PPx//Tz8f+Bstv/tH9p//Tz2//08/H/lsjx/2xqaf9samn/bGpp/2xqaf/0yJP/yfPx/2xqk//0yJP/9PPx//Tz8f+WyPH/lmpp/97zxv9sf7H/3rJ+//Tz8f/08/H/9PPx/2xqk//0yJP/9PPx//Tz8f/J8/H/bGqT//TIk/+03fH/gWp+//Tdsf/08/H/9PPx/97z8f9sf7H/9MiT/7Td8f+Ban7/9N2x//Tz8f/08/H/yfPx/2xqk//0yJP/9PPx/97z8f9sf7H/3rJ+//Tz8f/08/H/gbLb/7R/af/089v/9PPx//Tz8f/08/H/9PPx/8nz8f9sapP/9MiT/8nz8f9sapP/9MiT//Tz8f/08/H/lsjx/5Zqaf/088b/bJTG/8mUaf/08/H/9PPx//Tz8f+Bstv/lmpp//Tzxv/08/H/yfPx/2xqk//0yJP/9PPx/2yUxv+0f2n/9PPb//Tz8f+Bstv/lmpp//Tzxv+03fH/bGp+/7R/af/089v/9PPx/8nz8f9sapP/tH9p//Tz2//J8/H/bGqT/4Fqaf/03bH/9PPx/2yUxv/JlGn/9PPx/7Td8f/JlH7/9PPx//Tz8f+WyPH/gWpp//Tdsf/J8/H/bGqT/5Zqaf/088b/9PPx/2yUxv/JlGn/9PPx/7Td8f9san7/9MiT//Tz8f/e8/H/ : 0 : 0 : 0 : 
COPY FILE : C:\Ssc\X : C:\Ssc\NON
GOTO : ExcelWindow
ENDIF
COMMENT : pb === logout button--20250501
IF IMAGE : Qk2uAAAAAAAAADYAAAAoAAAAAwAAAAoAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAAAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//BQSm/wAA//8AAP//CAZ7/wAA//8AAP//AQHw/wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD5/wAA//8AAP// : 0 : 30 : 0 : 
GOTO : CheckNick
ENDIF
COMMENT : wb === tombol OK pada notice
IF IMAGE : Qk3CAAAAAAAAADYAAAAoAAAABwAAAAUAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA8nMa//32xf/osMX/+8oa//bp///ycxr///bF/+hzGv//6an/8tzw//vKGv/7/////dzF//bp///ocxr//+mp//Lc8P/7yhr//fb///v/8P/oc6n/8nMa//32xf/osMX/+8oa//bp///7yhr/+/////3cfv/59v//6HN+//vKGv/26f//6HMa//3cfv8= : 1 : 20 : 0 : 
Mouse : 0 : 0 : Click : 0 : 1 : 0
DELAY : 250
GOTO : PageLogout
ENDIF
DELAY : 2000
ENDREPEAT
DELAY : 500
COMMENT : ab === dormancy (Akun Kenonaktif)
IF IMAGE : Qk0WBQAAAAAAADYAAAAoAAAANAAAAAYAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAbJTG/7R/af/089v/9PPx/2yUxv9samn/9MiT//Tz8f9slMb/tH9p//Tz2//08/H/gbLb/5Zqaf/088b/tN3x/4Fqfv/03bH/9PPx//Tz8f/J8/H/bGqT//TIk//08/H/3vPx/2x/sf/esn7/9PPx//Tz8f+Bstv/tH9p//Tz2/9slMb/yZRp//Tz8f/08/H/bJTG/2xqaf/0yJP/yfPx/2xqk//0yJP/9PPx//Tz8f+WyPH/lmpp//Tzxv+03fH/bGp+//TIk//08/H/3vPx/2xqk//0yJP/9PPx//Tz8f/J8/H/bGqT//TIk/+03fH/gWp+//Tdsf/08/H/9PPx/8nz8f9sapP/9MiT/7Td8f+Ban7/9N2x//Tz8f/08/H/yfPx/2xqk//0yJP/9PPx/97z8f9sf7H/3rJ+//Tz8f/08/H/gbLb/7R/af/e89v/bH+x/96yfv/08/H/9PPx/8nz8f9sapP/9MiT/8nz8f9sapP/9MiT//Tz8f/08/H/lsjx/5Zqaf/088b/bJTG/8mUaf/08/H/9PPx//Tz8f+Ban7/9N2x//Tz8f/08/H/yfPx/2xqk//0yJP/lsjx/5Zqaf/088b/9PPx//Tz8f/08/H/bJTG/96yfv+03fH/gWp+//Tdsf/08/H/9PPx/8nz8f9sapP/9MiT//Tz8f/e8/H/bH+x/96yfv/08/H/9PPx/4Gy2/+0f2n/9PPb/4Gy2/9samn/9MiT//Tz8f/J8/H/bGqT//TIk//J8/H/bGqT//TIk//08/H/9PPx/5bI8f+Wamn/3vPG/2x/sf/esn7/9PPx//Tz8f/08/H/gWp+//Tdsf/08/H/9PPx/8nz8f9sapP/9MiT/5bI8f+Wamn/9PPG//Tz8f/08/H/9PPx/2yUxv/esn7/tN3x/4Fqfv/03bH/9PPx//Tz8f/J8/H/bGqT//TIk//08/H/3vPx/2x/sf/esn7/9PPx//Tz8f+Bstv/tH9p//Tz2//08/H/lsjx/2xqaf9samn/bGpp/2xqaf/0yJP/yfPx/2xqk//0yJP/9PPx//Tz8f+WyPH/lmpp/97zxv9sf7H/3rJ+//Tz8f/08/H/9PPx/2xqk//0yJP/9PPx//Tz8f/J8/H/bGqT//TIk/+03fH/gWp+//Tdsf/08/H/9PPx/97z8f9sf7H/9MiT/7Td8f+Ban7/9N2x//Tz8f/08/H/yfPx/2xqk//0yJP/9PPx/97z8f9sf7H/3rJ+//Tz8f/08/H/gbLb/7R/af/089v/9PPx//Tz8f/08/H/9PPx/8nz8f9sapP/9MiT/8nz8f9sapP/9MiT//Tz8f/08/H/lsjx/5Zqaf/088b/bJTG/8mUaf/08/H/9PPx//Tz8f+Bstv/lmpp//Tzxv/08/H/yfPx/2xqk//0yJP/9PPx/2yUxv+0f2n/9PPb//Tz8f+Bstv/lmpp//Tzxv+03fH/bGp+/7R/af/089v/9PPx/8nz8f9sapP/tH9p//Tz2//J8/H/bGqT/4Fqaf/03bH/9PPx/2yUxv/JlGn/9PPx/7Td8f/JlH7/9PPx//Tz8f+WyPH/gWpp//Tdsf/J8/H/bGqT/5Zqaf/088b/9PPx/2yUxv/JlGn/9PPx/7Td8f9san7/9MiT//Tz8f/e8/H/ : 0 : 0 : 0 : 
COPY FILE : C:\Ssc\X : C:\Ssc\NON
GOTO : ExcelWindow
ENDIF
COMMENT : pb === Akun nonaktif
IF IMAGE : Qk0GAQAAAAAAADYAAAAoAAAAGgAAAAIAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAnXV1//Pzy/+23/P/dXWJ/4WEdf91dYX/tol1//Pz3//z8/P/ncvz/3V1df+FhIH/dXV1/8ufdf/z8/P/8/Pz//Pz8//z8/P/3+3z/521y/91d4X/tol1//Pz3/91n8v/nXV1//Pzy/+ddXX/8/PL/7bf8/91dYn/xp91/32n0v+FdXX/89iu//Pz8/+dy/P/dXV1/861if91kr7/mnd1//Prwv/z8/P/ss3n/6Kjov/z2b7/3/Pz/3WJtv+2iXX/8/Pf/3Wfy/+ddXX/8/PL/w== : 0 : 0 : 0 : 
COPY FILE : C:\Ssc\X : C:\Ssc\NON
GOTO : ExcelWindow
ENDIF
COMMENT : pb === Login button--20240325
IF IMAGE : Qk2OAgAAAAAAADYAAAAoAAAAGQAAAAYAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAwXOi////+f///////////////////////////+////8IdOj/TQej//fY3P///////////////////////////8Hn//8IJsv/CAij/wgIo//BdK7////2/////////////////8Fzov////n///////f3/P/39/z/9/f8//f3/P/g9/z/RWzl//fY3P////////////f3/P/39/z/9/f8/////P//////uef//wgIy/+5dKP////2///////39///9/f8//f3/P/Bc6P////5/8Hv//8HB8v/CAej/wgIo/8ICKP/CAij/3QIo///7+j/9////zaS7f8ICKP/CAij/wgIo/+xXK7////2/9j///8ICNz/2KKj//////+x5///CCbD/wgIpP8ICKP/wXOi////+f/B7///BwfL/wcHo/8ICKP/Bwei/wgHo/90CKP//+/o/+////8Ic+j/CAij/wgIo/8ICKP/ogij////8P/Y////CAjc/9iio///////otj//woKpv8JCaX/CAik/8Fzo/////n/we///wcHy/8HB6P/Bwej/wgHo/8IB6P/dAij///v6P/v////CHTo/wgIo/8ICKP/CAij/6IIo/////D/2P///wgI3P/YoqP//////6LY//8JCaT/mgik//f37f/Bc6L////5/8Hv//8HB8v/Bwej/wcHo/8ICKP/CAij/3QHo///7+j/7////wh06P8ICKP/CAij/wgIo/+iCKP////w/9j///8ICNz/2KKk//////+i2P//CAij/5oIo//39+3/ : 1 : 20 : 0 : 
Mouse : 0 : 0 : Click : 0 : 1 : 0
DELAY : 1000
GOTO : LoginCheck
ENDIF
COMMENT : pb === logout button--20250501
IF IMAGE : Qk2uAAAAAAAAADYAAAAoAAAAAwAAAAoAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAAAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//BQSm/wAA//8AAP//CAZ7/wAA//8AAP//AQHw/wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD5/wAA//8AAP// : 0 : 30 : 0 : 
GOTO : CheckNick
ENDIF
DELAY : 500
COMMENT : ab === www.pointblank.id
IF IMAGE : Qk0uAQAAAAAAADYAAAAoAAAAHwAAAAIAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAxvPx/yQhe//0xXv/xvPx/yQhe//0xXv/9PPx/16k3f9eISD/9N+i//Tz8f8kfMP/fyEg//Tzw//08/H/JHzD/8Z8IP/08/H/JHzD/6ZcIP/0893/9PPx/yR8w/8kISD/9MV7//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx/8bz8f8kIXv/9MV7/8bz8f8kIXv/9MV7/6bf8f8kIVr/9MV7//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx/yR8w//GfCD/xvPx/yQhe//0xXv/9PPx//Tz8f/G8/H/JCF7//TFe//08/H/9PPx//Tz8f/08/H/9PPx//Tz8f8= : 0 : 0 : 0 : 
GOTO : CheckNick
ENDIF
COMMENT : pb === melampaui jumlah kegagalan login--20250627
IF IMAGE : Qk2mAgAAAAAAADYAAAAoAAAAJwAAAAQAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA//////////+Dzv//z4Ig/6zq//8kIV7//86B///////P////gyGB////zv9hq+r/z4Ig////////////JILO///Ogf//////z////2Ehgf//6qv/rOr//6xfXv///+r//////+r///9hX6v/rNer/yQhXv//zoH//////8////+DIYH////O/4PO///PgiD///////////+s6v//JCEg/+qrXv+Dzv//z4Ig//////+s6v//JCFe/yQhIP8kISD/gyEg////zv9hq+r/z4Ig////////////JILO///Ogf//////z////2Ehgf//6qv/rOr//6xfXv///+r//////+r///9hX6v//+qr/6zq//8kIV7/JCEg/yQhIP+DISD////O/2Gr6v/PgiD///////////+s6v//Yavq/+qrXv+Dzv//z4Ig///////////////////////P////gyGB////zv9hq+r/z4Ig////////////JILO///Ogf//////z////4Mhgf///87/rOr//6xfXv///+r//////+r///9hX6v//+qr/////////////////8////+DIYH////O/2Gr6v/PgiD///////////+s6v//YV+r///qq/+Dzv//z4Ig//////////////////////+s6v//gyFe////zv9hq+r/gyEg////zv/q////JF+r/6xfIP///+r/rOr//4MhXv///87/rOr//yQhXv//zoH//////6zq//+DIV7////O/////////////////6zq//+DIV7////O/2Gr6v/PgiD///////////+s6v// : 0 : 0 : 0 : 
COPY FILE : C:\Ssc\X : C:\Ssc\GAGALLOGIN
GOTO : ExcelWindow
ENDIF
GOTO : ChromeClose
COMMENT : =ChromeClose=NNRAU
LABEL : CheckNick
IF FILE EXISTS : C:\*NICK*
OPEN FILE : Chrome.exe : https://www.pointblank.id/game/profile : 0
DELAY : 4000
IF FILE EXISTS : C:\Ssc\LOGIN
ELSE
COPY FILE : C:\Ssc\X : C:\Ssc\LOGIN
ENDIF
DELAY : 1500
COMMENT : ab === profile
IF IMAGE : Qk1uAQAAAAAAADYAAAAoAAAAGgAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAlmpp//Tzxv/08/H/yfPx/2xqk//esn7/9PPx/97z8f9sf7H/yZRp//Tz8f+Bstv/tH9p//Tz2//08/H/yfPx/2xqk//0yJP/9PPx/2yUxv/JlGn/9PPx/2yUxv/JlGn/9PPx//Tz8f/JyJP/bGqT/5Zqaf/088b/yfPx/2xqk/9samn/bGpp/8mUaf/08/H/lsjx/2xqaf9samn/bGpp/5Zqaf/J88b/bGqT//TIk//08/H/bJTG/8mUaf/08/H/9PPx/2yUxv9samn/bGpp//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/gbLb/7R/af/089v/9PPx//Tz8f/08/H/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/9PPx//Tz8f/08/H/ : 0 : 0 : 0 : 
GOTO : Nick
ENDIF
Keyboard : ControlLeft : KeyDown
Keyboard : F5 : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 1000
Keyboard : Escape : KeyPress
DELAY : 1500
COMMENT : ad === profile
REPEAT : 15 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk1uAQAAAAAAADYAAAAoAAAAGgAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAlmpp//Tzxv/08/H/yfPx/2xqk//esn7/9PPx/97z8f9sf7H/yZRp//Tz8f+Bstv/tH9p//Tz2//08/H/yfPx/2xqk//0yJP/9PPx/2yUxv/JlGn/9PPx/2yUxv/JlGn/9PPx//Tz8f/JyJP/bGqT/5Zqaf/088b/yfPx/2xqk/9samn/bGpp/8mUaf/08/H/lsjx/2xqaf9samn/bGpp/5Zqaf/J88b/bGqT//TIk//08/H/bJTG/8mUaf/08/H/9PPx/2yUxv9samn/bGpp//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/gbLb/7R/af/089v/9PPx//Tz8f/08/H/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/9PPx//Tz8f/08/H/ : 0 : 0 : 0 : 
DELAY : 1000
Keyboard : ControlLeft : KeyDown
Keyboard : F5 : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 4500
GOTO : Nick
ENDIF
DELAY : 550
ENDREPEAT
GOTO : PageLogout
ENDIF
COPY FILE : C:\Ssc\X : C:\Ssc\1
COMMENT : =ChromeClose=NNRAU
LABEL : CheckExp
IF FILE EXISTS : C:\*EXP*
IF FILE EXISTS : C:\*NICK*
SWITCH TO WINDOW : *POINT BLANK* : 0
GOTO : Exp
ENDIF
OPEN FILE : Chrome.exe : https://www.pointblank.id/game/profile : 0
DELAY : 4500
IF FILE EXISTS : C:\Ssc\LOGIN
ELSE
COPY FILE : C:\Ssc\X : C:\Ssc\LOGIN
ENDIF
DELAY : 500
COMMENT : ab === profile
IF IMAGE : Qk1uAQAAAAAAADYAAAAoAAAAGgAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAlmpp//Tzxv/08/H/yfPx/2xqk//esn7/9PPx/97z8f9sf7H/yZRp//Tz8f+Bstv/tH9p//Tz2//08/H/yfPx/2xqk//0yJP/9PPx/2yUxv/JlGn/9PPx/2yUxv/JlGn/9PPx//Tz8f/JyJP/bGqT/5Zqaf/088b/yfPx/2xqk/9samn/bGpp/8mUaf/08/H/lsjx/2xqaf9samn/bGpp/5Zqaf/J88b/bGqT//TIk//08/H/bJTG/8mUaf/08/H/9PPx/2yUxv9samn/bGpp//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/gbLb/7R/af/089v/9PPx//Tz8f/08/H/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/9PPx//Tz8f/08/H/ : 0 : 0 : 0 : 
GOTO : Exp
ENDIF
Keyboard : ControlLeft : KeyDown
Keyboard : F5 : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 1000
Keyboard : Escape : KeyPress
DELAY : 1500
COMMENT : ad === profile
REPEAT : 15 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk1uAQAAAAAAADYAAAAoAAAAGgAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAlmpp//Tzxv/08/H/yfPx/2xqk//esn7/9PPx/97z8f9sf7H/yZRp//Tz8f+Bstv/tH9p//Tz2//08/H/yfPx/2xqk//0yJP/9PPx/2yUxv/JlGn/9PPx/2yUxv/JlGn/9PPx//Tz8f/JyJP/bGqT/5Zqaf/088b/yfPx/2xqk/9samn/bGpp/8mUaf/08/H/lsjx/2xqaf9samn/bGpp/5Zqaf/J88b/bGqT//TIk//08/H/bJTG/8mUaf/08/H/9PPx/2yUxv9samn/bGpp//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/gbLb/7R/af/089v/9PPx//Tz8f/08/H/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/9PPx//Tz8f/08/H/ : 0 : 0 : 0 : 
DELAY : 1000
Keyboard : ControlLeft : KeyDown
Keyboard : F5 : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 4000
GOTO : Exp
ENDIF
DELAY : 550
ENDREPEAT
GOTO : PageLogout
ENDIF
COPY FILE : C:\Ssc\1 : C:\Ssc\2
DELETE FILE : C:\Ssc\1
COMMENT : =ChromeClose=NNRAU
LABEL : CheckPangkat
IF FILE EXISTS : C:\*PANGKAT*
IF FILE EXISTS : C:\*NICK*
SWITCH TO WINDOW : *POINT BLANK* : 0
GOTO : Pangkat
ENDIF
IF FILE EXISTS : C:\*EXP*
SWITCH TO WINDOW : *POINT BLANK* : 0
GOTO : Pangkat
ENDIF
OPEN FILE : Chrome.exe : https://www.pointblank.id/game/profile : 0
DELAY : 4500
IF FILE EXISTS : C:\Ssc\LOGIN
ELSE
COPY FILE : C:\Ssc\X : C:\Ssc\LOGIN
ENDIF
DELAY : 500
COMMENT : ab === profile
IF IMAGE : Qk1uAQAAAAAAADYAAAAoAAAAGgAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAlmpp//Tzxv/08/H/yfPx/2xqk//esn7/9PPx/97z8f9sf7H/yZRp//Tz8f+Bstv/tH9p//Tz2//08/H/yfPx/2xqk//0yJP/9PPx/2yUxv/JlGn/9PPx/2yUxv/JlGn/9PPx//Tz8f/JyJP/bGqT/5Zqaf/088b/yfPx/2xqk/9samn/bGpp/8mUaf/08/H/lsjx/2xqaf9samn/bGpp/5Zqaf/J88b/bGqT//TIk//08/H/bJTG/8mUaf/08/H/9PPx/2yUxv9samn/bGpp//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/gbLb/7R/af/089v/9PPx//Tz8f/08/H/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/9PPx//Tz8f/08/H/ : 0 : 0 : 0 : 
GOTO : Pangkat
ENDIF
Keyboard : ControlLeft : KeyDown
Keyboard : F5 : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 1000
Keyboard : Escape : KeyPress
DELAY : 1500
COMMENT : ad === profile
REPEAT : 15 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk1uAQAAAAAAADYAAAAoAAAAGgAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAlmpp//Tzxv/08/H/yfPx/2xqk//esn7/9PPx/97z8f9sf7H/yZRp//Tz8f+Bstv/tH9p//Tz2//08/H/yfPx/2xqk//0yJP/9PPx/2yUxv/JlGn/9PPx/2yUxv/JlGn/9PPx//Tz8f/JyJP/bGqT/5Zqaf/088b/yfPx/2xqk/9samn/bGpp/8mUaf/08/H/lsjx/2xqaf9samn/bGpp/5Zqaf/J88b/bGqT//TIk//08/H/bJTG/8mUaf/08/H/9PPx/2yUxv9samn/bGpp//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/gbLb/7R/af/089v/9PPx//Tz8f/08/H/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/9PPx//Tz8f/08/H/ : 0 : 0 : 0 : 
DELAY : 1000
Keyboard : ControlLeft : KeyDown
Keyboard : F5 : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 4000
GOTO : Pangkat
ENDIF
DELAY : 550
ENDREPEAT
GOTO : PageLogout
ENDIF
COPY FILE : C:\Ssc\2 : C:\Ssc\3
DELETE FILE : C:\Ssc\2
COMMENT : =ChromeClose=NNRAU
LABEL : CheckShop
IF FILE EXISTS : C:\*SHOP*
IF FILE EXISTS : C:\Ssc\COPYLINK
DELETE FILE : C:\Ssc\COPYLINK
ELSE
COPY FILE : C:\Ssc\X : C:\Ssc\COPYLINK
GOTO : ExcelWindow
ENDIF
IF CLIPBOARD EQUALS : https : 0 : 1
SWITCH TO WINDOW : *POINT BLANK* : 0
DELAY : 250
IF WINDOW IN FOCUS : *POINT BLANK* : 0
ELSE
GOTO : PageLogout
ENDIF
ELSE
COPY FILE : C:\Ssc\X : C:\Ssc\SUKSES
GOTO : CheckLevel
ENDIF
Keyboard : ControlLeft : KeyDown
DELAY : 50
Keyboard : T : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 450
PASTE
DELAY : 450
Keyboard : Enter : KeyPress
DELAY : 3000
IF FILE EXISTS : C:\Ssc\LOGIN
ELSE
COPY FILE : C:\Ssc\X : C:\Ssc\LOGIN
ENDIF
DELAY : 500
COMMENT : ad === tokenshop
IF IMAGE : Qk2iAgAAAAAAADYAAAAoAAAAHwAAAAUAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA9PPx//Tz8f+Bstv/tH9p//Tz2//08/H/bJTG/8mUaf/08/H/9PPx//Tz8f/J8/H/gWqT//Tdsf+03fH/bGp+/2xqaf/JlGn/9PPx//Tz8f+03fH/bGp+/2xqaf9samn/bGpp/2xqaf9samn/3rJ+/8nz8f9sapP/9MiT//Tdsf/08/H/gbLb/7R/af/089v/9PPx/4Gy2/+0f2n/9PPb//Tz8f/08/H/tN3x/5Zqfv/088b/tN3x/4Fqfv+0yLH/bGp+//TIk//08/H/3vPx/2x/sf/0yJP/9PPx//Tz8f/e8/H/bH+x/96yfv/J8/H/bGqT//TIk//08/H/9PPx/4Gy2/+0f2n/9PPb//Tz8f/J8/H/bGqT/96yfv/08/H/3vPx/2x/sf/JlGn/9PPx/7Td8f+Ban7/9N2x/7Td8f9san7/9MiT//Tz8f+Bstv/tH9p//Tz2//08/H/tN3x/4Fqfv/03bH/yfPx/2xqk/+Wamn/9PPx/5bI8f9samn/bGpp/2xqaf+Bamn/9N2x/8nz8f9sapP/bGpp/2xqaf/JlGn/9PPx//Tz8f+03fH/gWp+//Tdsf/08/H/lsjx/2xqaf/esn7/9PPx/4Gy2/9samn/bGpp/2xqaf/0yJP/9PPx/8nz8f9sapP/yciT//Tz8f/08/H/gbLb/7R/af/089v/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/tN3x/4Fqfv/03bH/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f8= : 0 : 0 : 0 : 
GOTO : Shop
ENDIF
Keyboard : ControlLeft : KeyDown
Keyboard : F5 : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 1000
Keyboard : Escape : KeyPress
DELAY : 1500
COMMENT : ad === tokenshop
REPEAT : 15 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk2iAgAAAAAAADYAAAAoAAAAHwAAAAUAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA9PPx//Tz8f+Bstv/tH9p//Tz2//08/H/bJTG/8mUaf/08/H/9PPx//Tz8f/J8/H/gWqT//Tdsf+03fH/bGp+/2xqaf/JlGn/9PPx//Tz8f+03fH/bGp+/2xqaf9samn/bGpp/2xqaf9samn/3rJ+/8nz8f9sapP/9MiT//Tdsf/08/H/gbLb/7R/af/089v/9PPx/4Gy2/+0f2n/9PPb//Tz8f/08/H/tN3x/5Zqfv/088b/tN3x/4Fqfv+0yLH/bGp+//TIk//08/H/3vPx/2x/sf/0yJP/9PPx//Tz8f/e8/H/bH+x/96yfv/J8/H/bGqT//TIk//08/H/9PPx/4Gy2/+0f2n/9PPb//Tz8f/J8/H/bGqT/96yfv/08/H/3vPx/2x/sf/JlGn/9PPx/7Td8f+Ban7/9N2x/7Td8f9san7/9MiT//Tz8f+Bstv/tH9p//Tz2//08/H/tN3x/4Fqfv/03bH/yfPx/2xqk/+Wamn/9PPx/5bI8f9samn/bGpp/2xqaf+Bamn/9N2x/8nz8f9sapP/bGpp/2xqaf/JlGn/9PPx//Tz8f+03fH/gWp+//Tdsf/08/H/lsjx/2xqaf/esn7/9PPx/4Gy2/9samn/bGpp/2xqaf/0yJP/9PPx/8nz8f9sapP/yciT//Tz8f/08/H/gbLb/7R/af/089v/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/tN3x/4Fqfv/03bH/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f8= : 0 : 0 : 0 : 
DELAY : 1000
Keyboard : ControlLeft : KeyDown
Keyboard : F5 : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 1000
GOTO : Shop
ENDIF
DELAY : 550
ENDREPEAT
GOTO : PageLogout
ENDIF
COPY FILE : C:\Ssc\3 : C:\Ssc\4
DELETE FILE : C:\Ssc\3
DELAY : 500
COPY FILE : C:\Ssc\4 : C:\Ssc\5
DELETE FILE : C:\Ssc\4
COMMENT : =ChromeClose=NNRAU
LABEL : CheckLevel
IF FILE EXISTS : C:\*LEVEL*
OPEN FILE : Chrome.exe : https://www.pointblank.id/webstore/goods/battlepass : 0
DELAY : 2000
IF FILE EXISTS : C:\Ssc\LOGIN
ELSE
COPY FILE : C:\Ssc\X : C:\Ssc\LOGIN
ENDIF
DELAY : 500
COMMENT : ad === shop
IF IMAGE : Qk3OBAAAAAAAADYAAAAoAAAAMQAAAAYAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAgWp+//Tdsf/08/H/9PPx/5bI8f+Wamn/lsjG/5Zqaf/088b/9PPx//Tz8f+Bstv/tH9p//Tz2/+03fH/gWp+//Tdsf/08/H/9PPx/2yUxv/JlGn/9PPx//Tz8f/J8/H/bGqT//TIk/+03fH/bGp+//TIk//08/H/9PPx//Tz8f/08/H/9PPx/4Gy2/+0f2n/9PPb//Tz8f/08/H/bJTG/8mUaf+WyPH/lmpp//Tzxv/08/H/9PPx/4Gy2/+0f2n/9PPb/4Fqfv/03bH/9PPx//Tz8f+03fH/gWp+/8ndsf9sapP/tH9p//Tz2//08/H/gbLb/7R/af/089v/tN3x/4Fqfv/03bH/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/yfPx/2xqk//0yJP/lsjx/5Zqaf/088b/9PPx//Tz8f/08/H/9PPx//Tz8f+Bstv/tH9p//Tz2//08/H/9PPx/4Gy2/+0f2n/yfPb/2xqk/+0f2n/9PPb//Tz8f+Bstv/tH9p//Tz2/+Ban7/9N2x//Tz8f/08/H/tN3x/4Fqfv/03bH/3vPx/2x/sf9samn/bGpp/2xqaf+0f2n/9PPb/7Td8f+Ban7/9N2x//Tz8f/08/H/bJTG/8mUaf/08/H/9PPx/8nz8f9sapP/9MiT/5bI8f9samn/bGpp/2xqaf9samn/bGpp/2xqaf/0yJP/gbLb/7R/af/089v/9PPx//Tz8f+Bstv/tH9p//Tz2//e8/H/bH+x/2xqaf9samn/bGpp/7R/af/089v/gWp+//Tdsf/08/H/9PPx/5bI8f+Wamn/9PPG//Tz8f/08/H/9PPx//Tz8f+Bstv/tH9p//Tz2/+03fH/gWp+//Tdsf/08/H/9PPx/2yUxv/JlGn/9PPx//Tz8f/J8/H/bGqT//TIk//J8/H/gWqT//Tdsf/08/H/9PPx/8nz8f9sapP/9MiT/4Gy2/+0f2n/9PPb//Tz8f/08/H/bJTG/8mUaf/08/H/9PPx//Tz8f/08/H/9PPx/4Gy2/+0f2n/9PPb/2xqfv+0f2n/9PPb//Tz8f9slMb/yZRp//Tz8f+BlMb/9N2x//Tz8f/e8/H/bH+x/8mUaf/08/H/tN3x/4Fqfv/03bH/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/yfPx/2xqk//0yJP/9PPx/2yUxv/JlGn/9PPx//Tz8f+WyPH/lmpp//Tzxv+Bstv/bGpp//TIk//08/H/tN3x/2xqfv/0yJP/9PPx/4GUxv/03bH/9PPx/97z8f9sf7H/yZRp//Tz8f+Ban7/lrKx/2xqaf9samn/tH9p//Tz2//08/H/bJTG/2xqaf9samn/bGpp/7R/af/089v/yfPx/2xqk/9samn/bGpp/2xqaf99kHr/bGpp/2xqaf9samn/lmpp/8nzxv9sapP/9MiT//Tz8f/08/H/bJTG/2xqaf9samn/gWpp//Tdsf/08/H/gbLb/7R/af9slLH/bGpp/2xqaf/JlGn/9PPx//Tz8f9slMb/bGpp/2xqaf9samn/tH9p//Tz2//08/H/ : 0 : 0 : 0 : 
GOTO : Level
ENDIF
DELAY : 50
Keyboard : ControlLeft : KeyDown
Keyboard : F5 : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 1000
Keyboard : Escape : KeyPress
DELAY : 500
COMMENT : ad === shop
REPEAT : 15 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk3OBAAAAAAAADYAAAAoAAAAMQAAAAYAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAgWp+//Tdsf/08/H/9PPx/5bI8f+Wamn/lsjG/5Zqaf/088b/9PPx//Tz8f+Bstv/tH9p//Tz2/+03fH/gWp+//Tdsf/08/H/9PPx/2yUxv/JlGn/9PPx//Tz8f/J8/H/bGqT//TIk/+03fH/bGp+//TIk//08/H/9PPx//Tz8f/08/H/9PPx/4Gy2/+0f2n/9PPb//Tz8f/08/H/bJTG/8mUaf+WyPH/lmpp//Tzxv/08/H/9PPx/4Gy2/+0f2n/9PPb/4Fqfv/03bH/9PPx//Tz8f+03fH/gWp+/8ndsf9sapP/tH9p//Tz2//08/H/gbLb/7R/af/089v/tN3x/4Fqfv/03bH/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/yfPx/2xqk//0yJP/lsjx/5Zqaf/088b/9PPx//Tz8f/08/H/9PPx//Tz8f+Bstv/tH9p//Tz2//08/H/9PPx/4Gy2/+0f2n/yfPb/2xqk/+0f2n/9PPb//Tz8f+Bstv/tH9p//Tz2/+Ban7/9N2x//Tz8f/08/H/tN3x/4Fqfv/03bH/3vPx/2x/sf9samn/bGpp/2xqaf+0f2n/9PPb/7Td8f+Ban7/9N2x//Tz8f/08/H/bJTG/8mUaf/08/H/9PPx/8nz8f9sapP/9MiT/5bI8f9samn/bGpp/2xqaf9samn/bGpp/2xqaf/0yJP/gbLb/7R/af/089v/9PPx//Tz8f+Bstv/tH9p//Tz2//e8/H/bH+x/2xqaf9samn/bGpp/7R/af/089v/gWp+//Tdsf/08/H/9PPx/5bI8f+Wamn/9PPG//Tz8f/08/H/9PPx//Tz8f+Bstv/tH9p//Tz2/+03fH/gWp+//Tdsf/08/H/9PPx/2yUxv/JlGn/9PPx//Tz8f/J8/H/bGqT//TIk//J8/H/gWqT//Tdsf/08/H/9PPx/8nz8f9sapP/9MiT/4Gy2/+0f2n/9PPb//Tz8f/08/H/bJTG/8mUaf/08/H/9PPx//Tz8f/08/H/9PPx/4Gy2/+0f2n/9PPb/2xqfv+0f2n/9PPb//Tz8f9slMb/yZRp//Tz8f+BlMb/9N2x//Tz8f/e8/H/bH+x/8mUaf/08/H/tN3x/4Fqfv/03bH/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/yfPx/2xqk//0yJP/9PPx/2yUxv/JlGn/9PPx//Tz8f+WyPH/lmpp//Tzxv+Bstv/bGpp//TIk//08/H/tN3x/2xqfv/0yJP/9PPx/4GUxv/03bH/9PPx/97z8f9sf7H/yZRp//Tz8f+Ban7/lrKx/2xqaf9samn/tH9p//Tz2//08/H/bJTG/2xqaf9samn/bGpp/7R/af/089v/yfPx/2xqk/9samn/bGpp/2xqaf99kHr/bGpp/2xqaf9samn/lmpp/8nzxv9sapP/9MiT//Tz8f/08/H/bJTG/2xqaf9samn/gWpp//Tdsf/08/H/gbLb/7R/af9slLH/bGpp/2xqaf/JlGn/9PPx//Tz8f9slMb/bGpp/2xqaf9samn/tH9p//Tz2//08/H/ : 0 : 0 : 0 : 
DELAY : 1000
Keyboard : ControlLeft : KeyDown
Keyboard : F5 : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 1000
GOTO : Level
ENDIF
DELAY : 550
ENDREPEAT
GOTO : PageLogout
ENDIF
COPY FILE : C:\Ssc\5 : C:\Ssc\6
DELETE FILE : C:\Ssc\5
COMMENT : =ChromeClose=NNRAU
LABEL : CheckTopup
IF FILE EXISTS : C:\*TOPUP*
IF FILE EXISTS : C:\Ssc\LOGIN
ELSE
COPY FILE : C:\Ssc\X : C:\Ssc\LOGIN
ENDIF
IF FILE EXISTS : C:\Ssc\COPYVOUCHER
DELETE FILE : C:\Ssc\COPYVOUCHER
ELSE
OPEN FILE : Chrome.exe : https://www.pointblank.id/topup/auth : 0
DELAY : 3000
COPY FILE : C:\Ssc\X : C:\Ssc\COPYVOUCHER
DELAY : 2000
GOTO : ExcelWindow
ENDIF
IF CLIPBOARD EQUALS : https : 0 : 3
COPY FILE : C:\Ssc\X : C:\Ssc\KOSONG
COPY FILE : C:\Ssc\X : C:\Ssc\SUKSES
GOTO : CheckCash
ELSE
SWITCH TO WINDOW : *TOP UP* : 0
DELAY : 250
IF WINDOW IN FOCUS : *TOP UP* : 0
ELSE
GOTO : PageLogout
ENDIF
ENDIF
COMMENT : ad === topup
IF IMAGE : Qk2KAQAAAAAAADYAAAAoAAAAEQAAAAUAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAgWp+//Tdsf/08/H/9PPx/97z8f9sf7H/9MiT/7Td8f+Ban7/9N2x//Tz8f/08/H/lsjx/5Zqaf/088b/bJTG/8mUaf9slMb/tH9p//Tz2//08/H/gbLb/5Zqaf/088b/tN3x/2xqfv/JlGn/9PPx/97z8f9sf7H/yZRp//Tz8f9slMb/yZRp//Tz8f9slMb/bGpp/2xqaf+Wamn/9PPG//Tz8f+03fH/gWp+/5aysf9samn/bGpp/5Zqaf/088b/9PPx/2yUxv/JlGn/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f+0f2n/9PPb//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx/w== : 0 : 0 : 0 : 
GOTO : Topup
ENDIF
DELAY : 50
Keyboard : ControlLeft : KeyDown
Keyboard : F5 : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 1000
Keyboard : Escape : KeyPress
DELAY : 500
COMMENT : ad === topup
REPEAT : 15 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk2KAQAAAAAAADYAAAAoAAAAEQAAAAUAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAgWp+//Tdsf/08/H/9PPx/97z8f9sf7H/9MiT/7Td8f+Ban7/9N2x//Tz8f/08/H/lsjx/5Zqaf/088b/bJTG/8mUaf9slMb/tH9p//Tz2//08/H/gbLb/5Zqaf/088b/tN3x/2xqfv/JlGn/9PPx/97z8f9sf7H/yZRp//Tz8f9slMb/yZRp//Tz8f9slMb/bGpp/2xqaf+Wamn/9PPG//Tz8f+03fH/gWp+/5aysf9samn/bGpp/5Zqaf/088b/9PPx/2yUxv/JlGn/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f+0f2n/9PPb//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx/w== : 0 : 0 : 0 : 
DELAY : 1000
Keyboard : ControlLeft : KeyDown
Keyboard : F5 : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 1000
GOTO : Topup
ENDIF
DELAY : 550
ENDREPEAT
GOTO : PageLogout
ENDIF
COPY FILE : C:\Ssc\6 : C:\Ssc\7
DELETE FILE : C:\Ssc\6
COMMENT : =ChromeClose=NNRAU
LABEL : CheckCash
IF FILE EXISTS : C:\*CASH*
OPEN FILE : Chrome.exe : https://www.pointblank.id/webstore/goods/battlepass : 0
DELAY : 2000
IF FILE EXISTS : C:\Ssc\LOGIN
ELSE
COPY FILE : C:\Ssc\X : C:\Ssc\LOGIN
ENDIF
DELAY : 500
COMMENT : ad === shop
IF IMAGE : Qk3OBAAAAAAAADYAAAAoAAAAMQAAAAYAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAgWp+//Tdsf/08/H/9PPx/5bI8f+Wamn/lsjG/5Zqaf/088b/9PPx//Tz8f+Bstv/tH9p//Tz2/+03fH/gWp+//Tdsf/08/H/9PPx/2yUxv/JlGn/9PPx//Tz8f/J8/H/bGqT//TIk/+03fH/bGp+//TIk//08/H/9PPx//Tz8f/08/H/9PPx/4Gy2/+0f2n/9PPb//Tz8f/08/H/bJTG/8mUaf+WyPH/lmpp//Tzxv/08/H/9PPx/4Gy2/+0f2n/9PPb/4Fqfv/03bH/9PPx//Tz8f+03fH/gWp+/8ndsf9sapP/tH9p//Tz2//08/H/gbLb/7R/af/089v/tN3x/4Fqfv/03bH/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/yfPx/2xqk//0yJP/lsjx/5Zqaf/088b/9PPx//Tz8f/08/H/9PPx//Tz8f+Bstv/tH9p//Tz2//08/H/9PPx/4Gy2/+0f2n/yfPb/2xqk/+0f2n/9PPb//Tz8f+Bstv/tH9p//Tz2/+Ban7/9N2x//Tz8f/08/H/tN3x/4Fqfv/03bH/3vPx/2x/sf9samn/bGpp/2xqaf+0f2n/9PPb/7Td8f+Ban7/9N2x//Tz8f/08/H/bJTG/8mUaf/08/H/9PPx/8nz8f9sapP/9MiT/5bI8f9samn/bGpp/2xqaf9samn/bGpp/2xqaf/0yJP/gbLb/7R/af/089v/9PPx//Tz8f+Bstv/tH9p//Tz2//e8/H/bH+x/2xqaf9samn/bGpp/7R/af/089v/gWp+//Tdsf/08/H/9PPx/5bI8f+Wamn/9PPG//Tz8f/08/H/9PPx//Tz8f+Bstv/tH9p//Tz2/+03fH/gWp+//Tdsf/08/H/9PPx/2yUxv/JlGn/9PPx//Tz8f/J8/H/bGqT//TIk//J8/H/gWqT//Tdsf/08/H/9PPx/8nz8f9sapP/9MiT/4Gy2/+0f2n/9PPb//Tz8f/08/H/bJTG/8mUaf/08/H/9PPx//Tz8f/08/H/9PPx/4Gy2/+0f2n/9PPb/2xqfv+0f2n/9PPb//Tz8f9slMb/yZRp//Tz8f+BlMb/9N2x//Tz8f/e8/H/bH+x/8mUaf/08/H/tN3x/4Fqfv/03bH/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/yfPx/2xqk//0yJP/9PPx/2yUxv/JlGn/9PPx//Tz8f+WyPH/lmpp//Tzxv+Bstv/bGpp//TIk//08/H/tN3x/2xqfv/0yJP/9PPx/4GUxv/03bH/9PPx/97z8f9sf7H/yZRp//Tz8f+Ban7/lrKx/2xqaf9samn/tH9p//Tz2//08/H/bJTG/2xqaf9samn/bGpp/7R/af/089v/yfPx/2xqk/9samn/bGpp/2xqaf99kHr/bGpp/2xqaf9samn/lmpp/8nzxv9sapP/9MiT//Tz8f/08/H/bJTG/2xqaf9samn/gWpp//Tdsf/08/H/gbLb/7R/af9slLH/bGpp/2xqaf/JlGn/9PPx//Tz8f9slMb/bGpp/2xqaf9samn/tH9p//Tz2//08/H/ : 0 : 0 : 0 : 
GOTO : Cash
ENDIF
DELAY : 50
Keyboard : ControlLeft : KeyDown
Keyboard : F5 : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 1000
Keyboard : Escape : KeyPress
DELAY : 500
COMMENT : ad === shop
REPEAT : 15 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk3OBAAAAAAAADYAAAAoAAAAMQAAAAYAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAgWp+//Tdsf/08/H/9PPx/5bI8f+Wamn/lsjG/5Zqaf/088b/9PPx//Tz8f+Bstv/tH9p//Tz2/+03fH/gWp+//Tdsf/08/H/9PPx/2yUxv/JlGn/9PPx//Tz8f/J8/H/bGqT//TIk/+03fH/bGp+//TIk//08/H/9PPx//Tz8f/08/H/9PPx/4Gy2/+0f2n/9PPb//Tz8f/08/H/bJTG/8mUaf+WyPH/lmpp//Tzxv/08/H/9PPx/4Gy2/+0f2n/9PPb/4Fqfv/03bH/9PPx//Tz8f+03fH/gWp+/8ndsf9sapP/tH9p//Tz2//08/H/gbLb/7R/af/089v/tN3x/4Fqfv/03bH/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/yfPx/2xqk//0yJP/lsjx/5Zqaf/088b/9PPx//Tz8f/08/H/9PPx//Tz8f+Bstv/tH9p//Tz2//08/H/9PPx/4Gy2/+0f2n/yfPb/2xqk/+0f2n/9PPb//Tz8f+Bstv/tH9p//Tz2/+Ban7/9N2x//Tz8f/08/H/tN3x/4Fqfv/03bH/3vPx/2x/sf9samn/bGpp/2xqaf+0f2n/9PPb/7Td8f+Ban7/9N2x//Tz8f/08/H/bJTG/8mUaf/08/H/9PPx/8nz8f9sapP/9MiT/5bI8f9samn/bGpp/2xqaf9samn/bGpp/2xqaf/0yJP/gbLb/7R/af/089v/9PPx//Tz8f+Bstv/tH9p//Tz2//e8/H/bH+x/2xqaf9samn/bGpp/7R/af/089v/gWp+//Tdsf/08/H/9PPx/5bI8f+Wamn/9PPG//Tz8f/08/H/9PPx//Tz8f+Bstv/tH9p//Tz2/+03fH/gWp+//Tdsf/08/H/9PPx/2yUxv/JlGn/9PPx//Tz8f/J8/H/bGqT//TIk//J8/H/gWqT//Tdsf/08/H/9PPx/8nz8f9sapP/9MiT/4Gy2/+0f2n/9PPb//Tz8f/08/H/bJTG/8mUaf/08/H/9PPx//Tz8f/08/H/9PPx/4Gy2/+0f2n/9PPb/2xqfv+0f2n/9PPb//Tz8f9slMb/yZRp//Tz8f+BlMb/9N2x//Tz8f/e8/H/bH+x/8mUaf/08/H/tN3x/4Fqfv/03bH/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/yfPx/2xqk//0yJP/9PPx/2yUxv/JlGn/9PPx//Tz8f+WyPH/lmpp//Tzxv+Bstv/bGpp//TIk//08/H/tN3x/2xqfv/0yJP/9PPx/4GUxv/03bH/9PPx/97z8f9sf7H/yZRp//Tz8f+Ban7/lrKx/2xqaf9samn/tH9p//Tz2//08/H/bJTG/2xqaf9samn/bGpp/7R/af/089v/yfPx/2xqk/9samn/bGpp/2xqaf99kHr/bGpp/2xqaf9samn/lmpp/8nzxv9sapP/9MiT//Tz8f/08/H/bJTG/2xqaf9samn/gWpp//Tdsf/08/H/gbLb/7R/af9slLH/bGpp/2xqaf/JlGn/9PPx//Tz8f9slMb/bGpp/2xqaf9samn/tH9p//Tz2//08/H/ : 0 : 0 : 0 : 
DELAY : 1000
Keyboard : ControlLeft : KeyDown
Keyboard : F5 : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 1000
GOTO : Cash
ENDIF
DELAY : 550
ENDREPEAT
GOTO : PageLogout
ENDIF
COPY FILE : C:\Ssc\7 : C:\Ssc\8
DELETE FILE : C:\Ssc\7
COMMENT : =ChromeClose=NNRAU
LABEL : CheckPassword
IF FILE EXISTS : C:\*VERIF*
GOTO : Verif
ENDIF
IF FILE EXISTS : C:\*PASSWORD*
LABEL : Verif
IF FILE EXISTS : C:\Ssc\7
DELETE FILE : C:\Ssc\7
GOTO : Re-Check
ENDIF
IF FILE EXISTS : C:\*PWAS*
SET CLIPBOARD : Password123 : 0 : 
GOTO : Re-Check
ENDIF
COPY FILE : C:\Ssc\X : C:\Ssc\SUKSES
IF FILE EXISTS : C:\PASSWORD
GOTO : Re-Check
ENDIF
COPY FILE : C:\Ssc\X : C:\Ssc\COPYPW1
GOTO : ExcelWindow
LABEL : Re-Check
OPEN FILE : Chrome.exe : https://www.pointblank.id/mypage/info : 0
DELAY : 2000
IF FILE EXISTS : C:\Ssc\LOGIN
ELSE
COPY FILE : C:\Ssc\X : C:\Ssc\LOGIN
ENDIF
DELAY : 500
COMMENT : ad === info
IF IMAGE : Qk1WAQAAAAAAADYAAAAoAAAAGAAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA89yw/8jy8P9sapP/lmpp//Pyxf/z8vD/bJTF/8iUaf/z8vD/s9zw/4Fqfv/z3LD/8/Lw/8jy8P9sapP/3bJ+//Py8P/d8vD/bH+w/8iUaf/z8vD/8/Lw//Py8P/z8vD/89yw/8jy8P9sapP/yMeT/2xqk/9samn/lmpp//Pyxf/I8vD/bGqT/2xqaf9samn/bGpp//PHk//I8vD/bGqT/2xqaf9samn/yJRp//Py8P/z8vD/8/Lw//Py8P/z8vD/8/Lw//Py8P/z8vD/8/Lw//Py8P/z8vD/8/Lw//Py8P/z8vD/s9zw/4Fqfv/z3LD/8/Lw//Py8P/z8vD/8/Lw//Py8P/z8vD/8/Lw//Py8P/z8vD/8/Lw//Py8P/z8vD/ : 0 : 0 : 0 : 
GOTO : Password
ENDIF
DELAY : 50
Keyboard : ControlLeft : KeyDown
Keyboard : F5 : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 1000
Keyboard : Escape : KeyPress
DELAY : 500
COMMENT : ad === info
REPEAT : 15 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk1WAQAAAAAAADYAAAAoAAAAGAAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA89yw/8jy8P9sapP/lmpp//Pyxf/z8vD/bJTF/8iUaf/z8vD/s9zw/4Fqfv/z3LD/8/Lw/8jy8P9sapP/3bJ+//Py8P/d8vD/bH+w/8iUaf/z8vD/8/Lw//Py8P/z8vD/89yw/8jy8P9sapP/yMeT/2xqk/9samn/lmpp//Pyxf/I8vD/bGqT/2xqaf9samn/bGpp//PHk//I8vD/bGqT/2xqaf9samn/yJRp//Py8P/z8vD/8/Lw//Py8P/z8vD/8/Lw//Py8P/z8vD/8/Lw//Py8P/z8vD/8/Lw//Py8P/z8vD/s9zw/4Fqfv/z3LD/8/Lw//Py8P/z8vD/8/Lw//Py8P/z8vD/8/Lw//Py8P/z8vD/8/Lw//Py8P/z8vD/ : 0 : 0 : 0 : 
DELAY : 1000
Keyboard : ControlLeft : KeyDown
Keyboard : F5 : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 1000
GOTO : Password
ENDIF
DELAY : 550
ENDREPEAT
GOTO : PageLogout
ENDIF
IF FILE EXISTS : C:\Ssc\SUKSES
ELSE
COPY FILE : C:\Ssc\X : C:\Ssc\SUKSES
ENDIF
GOTO : ExcelWindow
LABEL : Nick
DELAY : 1000
COMMENT : pb === logout button--20250501
REPEAT : 15 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk2uAAAAAAAAADYAAAAoAAAAAwAAAAoAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAAAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//BQSm/wAA//8AAP//CAZ7/wAA//8AAP//AQHw/wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD5/wAA//8AAP// : 0 : 30 : 0 : 
EXIT LOOP
ENDIF
DELAY : 550
ENDREPEAT
COMMENT : ad === profile
IF IMAGE : Qk1uAQAAAAAAADYAAAAoAAAAGgAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAlmpp//Tzxv/08/H/yfPx/2xqk//esn7/9PPx/97z8f9sf7H/yZRp//Tz8f+Bstv/tH9p//Tz2//08/H/yfPx/2xqk//0yJP/9PPx/2yUxv/JlGn/9PPx/2yUxv/JlGn/9PPx//Tz8f/JyJP/bGqT/5Zqaf/088b/yfPx/2xqk/9samn/bGpp/8mUaf/08/H/lsjx/2xqaf9samn/bGpp/5Zqaf/J88b/bGqT//TIk//08/H/bJTG/8mUaf/08/H/9PPx/2yUxv9samn/bGpp//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/gbLb/7R/af/089v/9PPx//Tz8f/08/H/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/9PPx//Tz8f/08/H/ : 1 : 0 : 0 : 
SET CLIPBOARD : NICK : 0 : 
DELAY : 500
Mouse : C0 : C150 : Click : 0 : 0 : 0
DELAY : 50
Mouse : 0 : 0 : Click : 0 : 1 : 0
DELAY : 50
Mouse : 0 : 0 : Click : 0 : 1 : 0
DELAY : 50
Mouse : 0 : 0 : Click : 0 : 1 : 0
DELAY : 50
Keyboard : ShiftLeft : KeyDown
DELAY : 50
Keyboard : Left : KeyPress
Keyboard : ShiftLeft : KeyUp
DELAY : 100
Keyboard : ControlLeft : KeyDown
DELAY : 50
Keyboard : C : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 500
IF CLIPBOARD EQUALS : NICK : 0 : 0
Keyboard : ControlLeft : KeyDown
DELAY : 50
Keyboard : C : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 500
ENDIF
IF CLIPBOARD EQUALS : NICK : 0 : 0
Keyboard : ControlLeft : KeyDown
DELAY : 50
Keyboard : C : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 500
ENDIF
IF CLIPBOARD EQUALS : NICK : 0 : 0
GOTO : PageLogout
ENDIF
IF CLIPBOARD EQUALS : GAME : 0 : 1
Mouse : C0 : C100 : Click : 0 : 0 : 0
GOTO : PageInfo
ENDIF
IF CLIPBOARD EQUALS : have no : 0 : 1
COPY FILE : C:\Ssc\X : C:\Ssc\NONICK
GOTO : Step_PW
ENDIF
COPY FILE : C:\Ssc\X : C:\Ssc\PASTENICK
GOTO : ExcelWindow
ENDIF
GOTO : PageLogout
LABEL : Exp
DELAY : 1000
COMMENT : pb === logout button--20250501
REPEAT : 15 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk2uAAAAAAAAADYAAAAoAAAAAwAAAAoAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAAAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//BQSm/wAA//8AAP//CAZ7/wAA//8AAP//AQHw/wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD5/wAA//8AAP// : 0 : 30 : 0 : 
DELAY : 1000
EXIT LOOP
ENDIF
DELAY : 550
ENDREPEAT
COMMENT : ad === profile
IF IMAGE : Qk1uAQAAAAAAADYAAAAoAAAAGgAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAlmpp//Tzxv/08/H/yfPx/2xqk//esn7/9PPx/97z8f9sf7H/yZRp//Tz8f+Bstv/tH9p//Tz2//08/H/yfPx/2xqk//0yJP/9PPx/2yUxv/JlGn/9PPx/2yUxv/JlGn/9PPx//Tz8f/JyJP/bGqT/5Zqaf/088b/yfPx/2xqk/9samn/bGpp/8mUaf/08/H/lsjx/2xqaf9samn/bGpp/5Zqaf/J88b/bGqT//TIk//08/H/bJTG/8mUaf/08/H/9PPx/2yUxv9samn/bGpp//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/gbLb/7R/af/089v/9PPx//Tz8f/08/H/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/9PPx//Tz8f/08/H/ : 1 : 0 : 0 : 
SET CLIPBOARD : EXP : 0 : 
DELAY : 1500
Mouse : 596 : 316 : LeftButtonDown : 0 : 0 : 0
DELAY : 50
Mouse : C150 : C0 : Wheel : 0 : 0 : 0
DELAY : 50
Mouse : 890 : 318 : LeftButtonUp : 0 : 0 : 0
DELAY : 1000
Keyboard : ControlLeft : KeyDown
DELAY : 50
Keyboard : C : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 500
IF CLIPBOARD EQUALS : EXP : 0 : 0
Keyboard : ControlLeft : KeyDown
DELAY : 50
Keyboard : C : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 500
ENDIF
IF CLIPBOARD EQUALS : EXP : 0 : 0
Keyboard : ControlLeft : KeyDown
DELAY : 50
Keyboard : C : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 500
ENDIF
IF CLIPBOARD EQUALS : EXP : 0 : 0
GOTO : PageLogout
ENDIF
IF CLIPBOARD EQUALS : GAME : 0 : 1
Mouse : C0 : C100 : Click : 0 : 0 : 0
GOTO : PageInfo
ENDIF
COPY FILE : C:\Ssc\X : C:\Ssc\PASTEEXP
GOTO : ExcelWindow
ENDIF
GOTO : PageLogout
LABEL : Pangkat
DELAY : 1000
COMMENT : pb === logout button--20250501
REPEAT : 15 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk2uAAAAAAAAADYAAAAoAAAAAwAAAAoAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAAAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//BQSm/wAA//8AAP//CAZ7/wAA//8AAP//AQHw/wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD5/wAA//8AAP// : 0 : 30 : 0 : 
EXIT LOOP
ENDIF
DELAY : 550
ENDREPEAT
COMMENT : ad === profile
IF IMAGE : Qk1uAQAAAAAAADYAAAAoAAAAGgAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAlmpp//Tzxv/08/H/yfPx/2xqk//esn7/9PPx/97z8f9sf7H/yZRp//Tz8f+Bstv/tH9p//Tz2//08/H/yfPx/2xqk//0yJP/9PPx/2yUxv/JlGn/9PPx/2yUxv/JlGn/9PPx//Tz8f/JyJP/bGqT/5Zqaf/088b/yfPx/2xqk/9samn/bGpp/8mUaf/08/H/lsjx/2xqaf9samn/bGpp/5Zqaf/J88b/bGqT//TIk//08/H/bJTG/8mUaf/08/H/9PPx/2yUxv9samn/bGpp//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/gbLb/7R/af/089v/9PPx//Tz8f/08/H/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/9PPx//Tz8f/08/H/ : 1 : 0 : 0 : 
DELAY : 250
Mouse : 82 : 342 : RightClick : 0 : 0 : 0
DELAY : 64
Keyboard : Apps : KeyPress
DELAY : 250
COMMENT : wb === login dibutuhkan
IF IMAGE : Qk1iAQAAAAAAADYAAAAoAAAAGQAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA6v///2Ffq///6qv/rOr//6xfXv///+r/g87//8+CIP///////////8////+DIYH/z//O/2Ehgf//6qv///////////8kgs7//86B/6zq//+sX17////q//////+Dzv//rF8g/+r///9hX6v//+qr/6zq//+sX17////q/4PO//9hISD//+qr//////+Dzv//rF8g/8//6v9hIYH//+qr////////////JILO///Ogf+s6v//rF9e////6v//////g87//6xfIP8kISD/YSEg///qq/+s6v//rF9e////6v+Dzv//rIIg/yRfq/8kISD/gyEg////zv/P////YSGB///qq////////////ySCzv/qzoH/JF+r/yQhIP8kISD/gyEg/4POzv+sXyD/ : 0 : 0 : 0 : 
GOTO : LoginError
ENDIF
IF CLIPBOARD EQUALS : PANGKAT : 0 : 1
ELSE
SET CLIPBOARD : PANGKAT : 0 : 
DELAY : 250
ENDIF
COMMENT : wb copy image
IF IMAGE : Qk3OAQAAAAAAADYAAAAoAAAAMwAAAAIAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAYV+r///qq/+s6v//gyFe////zv8kgs7//86B/////////////////+r///8kX6v//86B/4PO///PgiD//////+r///9hX6v//+qr//////9hq+r/6qte//////+Dzv//JCEg/yQhIP8kISD/6qte/ySCzv//zoH///////////8kgs7//86B/4PO//8kISD/JCEg/yQhIP8kISD/rF8g////6v//////////////////////////////////////////////////////gyFe////zv9hq+r/6qte//////+Dzv//z4Ig/////////////////+r///8kX6v//86B/4PO//+DISD////O/8////8kIYH/6qte//////9hq+r/6qte//////////////////////8kgs7/6qte/4PO//+sXyD////q//////8kgs7//86B/8////+sX4H////q//////+Dzv//z4Ig//////////////////////////////////////////////////////////// : 1 : 0 : 0 : 
DELAY : 250
IF FILE EXISTS : C:\*PANGKAT2*
Keyboard : Y : KeyPress
ELSE
Keyboard : I : KeyPress
Keyboard : ControlLeft : KeyDown
Keyboard : Tab : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 1000
GOTO : Pangkat-Small
ENDIF
DELAY : 100
ELSE
IF CLIPBOARD EQUALS : 10 : 1 : 2
Mouse : C-20 : C0 : Click : 0 : 0 : 0
DELAY : 150
ENDIF
ENDIF
DELAY : 150
IF CLIPBOARD EQUALS : PANGKAT : 0 : 0
SET CLIPBOARD : PANGKAT1 : 0 : 
GOTO : Pangkat
ENDIF
IF CLIPBOARD EQUALS : PANGKAT1 : 0 : 0
SET CLIPBOARD : PANGKAT2 : 0 : 
GOTO : Pangkat
ENDIF
IF CLIPBOARD EQUALS : PANGKAT2 : 0 : 0
SET CLIPBOARD : PANGKAT3 : 0 : 
GOTO : Pangkat
ENDIF
IF CLIPBOARD EQUALS : PANGKAT3 : 0 : 0
COMMENT : wb left arrow GO BACK
IF IMAGE : Qk3qAAAAAAAAADYAAAAoAAAABQAAAAkAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAISwz/yEsM/8hLDP/ISwz/yEsM/8hLDP/ISwz/yEsM/8hLDP/iKrM/yEtM/8hLTP/IS0z/4iqzP8hLTP/Iy81/yMvNf+Iqsz/Iy81/yMvNf8fKzH/iKrM/4iqzP+Iqsz/iKrM/x8rMf8fKzH/iKrM/yMvNf8fKzH/Hysx/x8rMf8hLTP/iKrM/x8rMf8gLDL/ICwy/yEsM/8hLDP/iKrM/yAsMv8gLDL/Hysx/x8rMf8gLDL/ : 0 : 20 : 0 : 
COPY FILE : C:\Ssc\X : C:\Ssc\NONICK
GOTO : ExcelWindow
ENDIF
GOTO : PageLogout
ENDIF
IF FILE EXISTS : C:\*RANK*
ELSE
IF FILE EXISTS : C:\*PANGKAT2*
ELSE
LABEL : Pangkat-Small
Mouse : 750 : 50 : Click : 0 : 0 : 0
Keyboard : End : KeyPress
Keyboard : ControlLeft : KeyDown
Keyboard : Left : KeyPress
Keyboard : Left : KeyPress
Keyboard : ShiftLeft : KeyDown
Keyboard : Left : KeyPress
Keyboard : ShiftLeft : KeyUp
Keyboard : ControlLeft : KeyUp
DELAY : 100
Keyboard : Delete : KeyPress
DELAY : 100
Keyboard : ControlLeft : KeyDown
Keyboard : A : KeyPress
Keyboard : C : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 50
Keyboard : End : KeyPress
DELAY : 150
IF CLIPBOARD EQUALS : https : 0 : 1
IF FILE EXISTS : C:\*RANK*
COPY FILE : C:\Ssc\X : C:\Ssc\PASTEPANGKAT
GOTO : ExcelWindow
ENDIF
IF CLIPBOARD EQUALS : k_0.png : 0 : 1
GOTO : Nol
ENDIF
IF CLIPBOARD EQUALS : k_1.png : 0 : 1
GOTO : Nol
ENDIF
IF CLIPBOARD EQUALS : k_2.png : 0 : 1
GOTO : Nol
ENDIF
IF CLIPBOARD EQUALS : k_3.png : 0 : 1
GOTO : Nol
ENDIF
IF CLIPBOARD EQUALS : k_4.png : 0 : 1
GOTO : Nol
ENDIF
IF CLIPBOARD EQUALS : k_5.png : 0 : 1
GOTO : Nol
ENDIF
IF CLIPBOARD EQUALS : k_6.png : 0 : 1
GOTO : Nol
ENDIF
IF CLIPBOARD EQUALS : k_7.png : 0 : 1
GOTO : Nol
ENDIF
IF CLIPBOARD EQUALS : k_8.png : 0 : 1
GOTO : Nol
ENDIF
IF CLIPBOARD EQUALS : k_9.png : 0 : 1
LABEL : Nol
Keyboard : Left : KeyDown
Keyboard : Left : KeyUp
Keyboard : Left : KeyDown
Keyboard : Left : KeyUp
Keyboard : Left : KeyDown
Keyboard : Left : KeyUp
Keyboard : Left : KeyDown
Keyboard : Left : KeyUp
Keyboard : Left : KeyDown
Keyboard : Left : KeyUp
DELAY : 100
Keyboard : D0 : KeyPress
ENDIF
LABEL : Enter
Keyboard : Enter : KeyPress
DELAY : 2000
ENDIF
REPEAT : 10 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk32AAAAAAAAADYAAAAoAAAADAAAAAQAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAj0CR////1P//////0P///2xAkf/Q57X/bECR///ntf////////////////9ssez/j0CR////1P///////////9D///9sQJH//+e1////////////////////////////j0CR////1P//////0P///2xAkf/Q57X/bECR///ntf//////////////////////j0CR////1P+y5///bEBy///ntf//////0P///0NAkf//z5H///////////////// : 0 : 0 : 0 : 
EXIT LOOP
ENDIF
DELAY : 2000
ENDREPEAT
IF IMAGE : Qk32AAAAAAAAADYAAAAoAAAADAAAAAQAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAj0CR////1P//////0P///2xAkf/Q57X/bECR///ntf////////////////9ssez/j0CR////1P///////////9D///9sQJH//+e1////////////////////////////j0CR////1P//////0P///2xAkf/Q57X/bECR///ntf//////////////////////j0CR////1P+y5///bEBy///ntf//////0P///0NAkf//z5H///////////////// : 0 : 0 : 0 : 
Mouse : 699 : 547 : RightClick : 0 : 0 : 0
DELAY : 1000
Keyboard : Y : KeyPress
DELAY : 100
ELSE
LABEL : Re-Pangkat
Keyboard : ControlLeft : KeyDown
Keyboard : W : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 1000
GOTO : Pangkat
ENDIF
ENDIF
ENDIF
IF CLIPBOARD EQUALS : https : 0 : 1
IF FILE EXISTS : C:\*RANK*
ELSE
GOTO : Re-Pangkat
ENDIF
ENDIF
COPY FILE : C:\Ssc\X : C:\Ssc\PASTEPANGKAT
GOTO : ExcelWindow
ENDIF
GOTO : PageLogout
LABEL : Shop
DELAY : 1000
COMMENT : pb === logout button--20250501
REPEAT : 15 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk0yAQAAAAAAADYAAAAoAAAACQAAAAcAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAHx8f/xkZGf8TExP/RnGO/3PG//9zxv//SXaU/xMTE/8ZGRn/FRUV/xkZGf8ZGRn/PmuL/2S///9kv///PGmJ/xQUFP8XFxf/FBQU/xkZGf8VFRX/OGuM/1a8//9WvP//NWiJ/xcXF/8WFhb/ExMT/zh1mv8aGhr/NWuM/1G9/v9Rvf7/NWuM/x0dHf84eJz/GRkZ/0i36v8hOkb/M3CM/0zF/f9Mxf3/M3GN/ydJV/9Ju+//GRkZ/0vQ+/9L0Pv/S9D7/0vQ+/9L0Pv/S9D7/0vQ+/9L0Pv/GiAg/xkZGf8ZGRn/FxcX/xkZGf8WFhb/GRkZ/xkZGf8ZGRn/ : 0 : 30 : 0 : 
EXIT LOOP
ENDIF
DELAY : 550
ENDREPEAT
COMMENT : ad === tokenshop
IF IMAGE : Qk2iAgAAAAAAADYAAAAoAAAAHwAAAAUAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA9PPx//Tz8f+Bstv/tH9p//Tz2//08/H/bJTG/8mUaf/08/H/9PPx//Tz8f/J8/H/gWqT//Tdsf+03fH/bGp+/2xqaf/JlGn/9PPx//Tz8f+03fH/bGp+/2xqaf9samn/bGpp/2xqaf9samn/3rJ+/8nz8f9sapP/9MiT//Tdsf/08/H/gbLb/7R/af/089v/9PPx/4Gy2/+0f2n/9PPb//Tz8f/08/H/tN3x/5Zqfv/088b/tN3x/4Fqfv+0yLH/bGp+//TIk//08/H/3vPx/2x/sf/0yJP/9PPx//Tz8f/e8/H/bH+x/96yfv/J8/H/bGqT//TIk//08/H/9PPx/4Gy2/+0f2n/9PPb//Tz8f/J8/H/bGqT/96yfv/08/H/3vPx/2x/sf/JlGn/9PPx/7Td8f+Ban7/9N2x/7Td8f9san7/9MiT//Tz8f+Bstv/tH9p//Tz2//08/H/tN3x/4Fqfv/03bH/yfPx/2xqk/+Wamn/9PPx/5bI8f9samn/bGpp/2xqaf+Bamn/9N2x/8nz8f9sapP/bGpp/2xqaf/JlGn/9PPx//Tz8f+03fH/gWp+//Tdsf/08/H/lsjx/2xqaf/esn7/9PPx/4Gy2/9samn/bGpp/2xqaf/0yJP/9PPx/8nz8f9sapP/yciT//Tz8f/08/H/gbLb/7R/af/089v/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/tN3x/4Fqfv/03bH/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f8= : 0 : 0 : 0 : 
DELAY : 250
Mouse : 1226 : 626 : Click : 0 : 0 : 0
DELAY : 1000
REPEAT : 10 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk0uAgAAAAAAADYAAAAoAAAADgAAAAkAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAACE1s/wRGZf8eWHH/DkJc/w5CXP8ZU2n/ImaA/yJthv8xiKL/Oo2j/0OWrf9dvd3/Trvi/0+53v9Gkaz/P4Oa/x5cd/8eXHf/On6T/zp6kf8eWHH/Upyv/zqEm/86hJv/QYmf/1ivzv9Ou+L/Sbfh/zeZxf9mutr/On6T/yp4mv8eWHH/j+3//y5YaP9wvsr/MnOI/1631P9Yr87/Vsjv/0Wv0/9Ou+L/KnSW/yp4mv9Zor7/QI2q/02Kof87iqr/fs3W/zNwjv80bYP/U7/c/2DD3/9Bk7X/Sbfh/0av1/9Bk7X/S5ex/xJihf8qdJb/L4Kh/0qRpP8zcI7/HTpW/2Kqvv8nY3X/GVNp/0OWrf9SwOf/Rq/X/zuHpP9Ajar/NYCa/yxyjf8XYn//TYqh/wouT/9v0uf/buz//3TD0P8eWHH/ceL6/0+53v9Yyer/UaXC/0Cjx/9gyOX/dcTW/wNHb/8AQGb/ifL2/3f2//9f1PD/Tp+5/z50g/9dvd3/WMnq/1jJ6v88jar/RJ68/2zc8f+F1uP/Bk10/wZNdP+J8vb/gPb4/4ny9v9Kk6v/NG2D/0ujvP9k2fb/U7/c/ziMrf8vgqH/S6O8/5////8+j63/Bk10/1Giu/8td5L/PI2q/2W2zf8uaYT/WLTJ/2zo//87nbj/ : 0 : 0 : 0 : 
EXIT LOOP
ENDIF
DELAY : 1000
ENDREPEAT
Mouse : 1226 : 688 : Click : 0 : 0 : 0
DELAY : 1000
REPEAT : 10 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk0KAgAAAAAAADYAAAAoAAAACQAAAA0AAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAALEA4/x6Ahv8M1O7/CuL//wri//8K4v//F6Ox/x5/hf8wKx3/ANj//wDY//8A2P//ANj//wDY//8A2P//ANj//wDY//8Dyu3/AMv//wa14P8jY2n/MCsd/y8qHP8vKhz/GXaG/wa14P8Ay///BbTw/ys7N/8tKBr/MCsd/zArHf8rJhj/MCsd/xtrhf8Cvv//HHOV/zYxI/8yLR//MCsd/zArHf8wKx3/MCsd/xxthv8Msf7/IGF3/zArHf8wKx3/LSga/xmS0/8Rqf7/Ean+/xGp/v8Rqf7/IkpV/zArHf8wKx3/LSga/xGTwf8Msf7/DLH+/wyx/v8Msf7/IGF3/zYxI/8wKx3/KyYY/ywnGf8rJhj/MCsd/zArHf8vKhz/FoCV/zArHf8wKx3/MCsd/zArHf8wKx3/MCsd/zArHf8rJhj/A8vu/yk+Nf8rJhj/MCsd/y0oGv8wKx3/LTIm/wbA4P8A2P//CuL//w/J4P8lZmX/MCsd/ysmGP8nSEf/Eb3R/wri//8K4v//Ke7//ynu//8p7v//Ke7//ynu//8p7v//Ke7//ynu//8qnqP/NUc7/zyIhP9N6e7/UPn//1D5//9Q+f//RLOz/zhuZ/8rJhj/ : 0 : 0 : 0 : 
EXIT LOOP
ENDIF
DELAY : 1000
ENDREPEAT
Mouse : 1133 : 686 : Click : 0 : 0 : 0
DELAY : 1000
COPY FILE : C:\Ssc\X : C:\Ssc\SUKSES
IF IMAGE : Qk3iAwAAAAAAADYAAAAoAAAALwAAAAUAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA/////2Gr6v/qq17/rOr//+qrgf///////////ySCzv//zoH/g87//6xfIP///+r//////ySCzv+sXyD////q/ySCzv//zoH//////8////+DIYH////O//////+s6v//rF9e////6v9hq+r/gyEg////zv///////////+r///9hX6v//+qr/4PO//+DISD////O///////P////rF+B/+r/6v9hX6v//+qr////////////JILO///Ogf//////Yavq/+qrXv//////////////////////JILO/+qrXv+Dzv//z4Ig////////////rOr//6xfXv///+r/JILO///Ogf//////z////4Mhgf///87//////6zq//+sX17/6v/q/yRfq///zoH/////////////////6v///2Ffq///6qv/JILO///Ogf//////////////////////6v///2Ffq///6qv///////////8kgs7//86B//////9hq+r/6qte//////+Dzv//JCEg/yQhIP+sXyD////q/2Gr6v/PgiD///////////+s6v//rF9e////6v8kgs7//86B///////P////gyGB////zv//////rOr//6xfXv/q/+r/JF+r///Ogf/////////////////q////YV+r///qq/8kgs7/JCEg/yQhIP8kISD/JCEg/4MhIP/q/87/YV+r///qq////////////ySCzv//zoH//////2Gr6v/qq17/rOr//4MhXv///87/////////////////Yavq/8+CIP///////////6zq//+sX17////q/ySCzv//zoH//////8////+DIYH////O//////+s6v//rF9e/+r/6v8kX6v//86B/////////////////+r///9hX6v//+qr/ySCzv//zoH////////////P////gyGB/+r/zv9hX6v//+qr////////////JILO///Ogf/q////JF+r///Ogf+s6v//rF9e////6v//////g6vq///qq/9hq+r/z4Ig////////////rOr//6xfXv///+r/JILO///Ogf//////z////4Mhgf///87//////6zq//+sX17////q/4PO//+DISD////O////////////6v///2Ffq///6qv/rOr//8+CXv///////////4PO///PgiD/6v///yRfq//PgiD//////8////9hIYH//+qr/w== : 0 : 0 : 0 : 
COPY FILE : C:\Ssc\X : C:\Ssc\TOKENMIN
DELAY : 100
ENDIF
IF IMAGE : Qk3mAQAAAAAAADYAAAAoAAAAGwAAAAQAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAArF9e////6v//////6v///2Ffq//q6qv/JF+r/8+CIP///////////ySCzv//zoH/rOr//6xfXv///+r//////ySCzv+sXyD////q//////9hq+r/6qte//////////////////////8kgs7/rF9e////6v//////6v///2Ffq///6qv/6v///yRfq/8kISD/JCEg/yQhIP//zoH/rOr//6xfXv///+r///////////8kgs7/JCEg/yQhIP8kISD/6qte//////+Dzv//JCEg/yQhIP+sXyD/rF9e////6v//////6v///2Ffq///6qv//////////////////////ySCzv//zoH/rOr//6xfXv///+r///////////////////////////9hq+r/6qte/6zq//+DIV7////O////////////JCFe///Ogf//////rOr//4MhXv///87/////////////////6v///yRfq///zoH/rOr//6xfXv///+r///////////////////////////8kgs7/6qte/6zq//+sX17////q//////+Dq+r/ : 0 : 0 : 0 : 
COPY FILE : C:\Ssc\X : C:\Ssc\TOKENLIMIT
DELAY : 100
ENDIF
IF IMAGE : Qk0OAQAAAAAAADYAAAAoAAAACQAAAAYAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA6Mrb/+hzGv/ocxr//dx+//n2///oc37/+8oa//bp///ocxr/6HMa/+hzGv/ocxr/8nMa//32xf/osMX/+8oa//bp///ycxr/6HMa/+hzGv/ocxr/6HMa///pqf/y3PD/+8oa//v////93MX/6HMa/+hzGv/ocxr/6HMa///pqf/y3PD/+8oa//32///7//D/6HMa/+hzGv/ocxr/8nMa//32xf/osMX/+8oa//bp///7yhr/6Mrb/+hzGv/ocxr//dx+//n2///oc37/+8oa//bp///ocxr/ : 1 : 0 : 0 : 
Mouse : 0 : 0 : Click : 0 : 1 : 0
IF FILE EXISTS : C:\Ssc\TOKENMIN
ELSE
IF FILE EXISTS : C:\Ssc\TOKENLIMIT
ELSE
COPY FILE : C:\Ssc\X : C:\Ssc\TOKENBUY
ENDIF
ENDIF
DELAY : 1000
GOTO : ExcelWindow
ELSE
Keyboard : Enter : KeyPress
DELAY : 2000
IF IMAGE : Qk3WAgAAAAAAADYAAAAoAAAAKgAAAAQAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA9N2x//Tz8f/08/H/tN3x/4Fqfv/03bH/gbLb/7R/af/089v/9PPx//Tz8f+WyPH/lmpp//Tzxv9slMb/yZRp//Tz8f/08/H/9PPx/4Gy2/+0f2n/tN3b/4Fqfv/03bH/9PPx//Tz8f+03fH/gWp+//Tdsf/08/H/9PPx//Tz8f/08/H/lsjx/5Zqaf/088b/gbLb/8mUaf/08/H/9PPx//Tz8f+03fH/9PPG//Tz8f/08/H/tN3x/4Fqfv/03bH/bJTG/8mUaf/08/H/9PPx//Tz8f/J8/H/gWqT/97dsf9sf7H/3rJ+//Tz8f/08/H/9PPx/7Td8f+Wan7/lsjG/5Zqaf/088b/9PPx//Tz8f+03fH/gWp+//Tdsf/08/H/9PPx/4Gy2/9samn/bGpp/8mUaf/08/H/tN3x/5Zqfv/088b/9PPx//Tz8f+03fH/9PPG//Tz8f/08/H/tN3x/4Fqfv/03bH/bJTG/8mUaf/08/H/9PPx//Tz8f/J8/H/gWqT/97dsf9sf7H/3rJ+//Tz8f/08/H/9PPx/7Td8f+Wan7/lsjG/5Zqaf/088b/9PPx//Tz8f+03fH/gWp+//Tdsf+03fH/bGp+/2xqaf+Wamn/9PPG//Tz8f/08/H/3vPx/2x/sf/0yJP/9PPx//Tz8f+03fH/9N2x//Tz8f/08/H/tN3x/4Fqfv/03bH/gbLb/7R/af/089v/9PPx//Tz8f+03fH/lmp+//Tzxv9slMb/yZRp//Tz8f/08/H/9PPx/5bI8f+0f2n/tN3b/4Fqfv/03bH/9PPx//Tz8f+03fH/gWp+//Tdsf+Bstv/tH9p//Tz2//08/H/9PPx//Tz8f/08/H/9PPx/4Gy2//JlGn/9PPx//Tz8f+03fH/ : 0 : 0 : 0 : 
COPY FILE : C:\Ssc\X : C:\Ssc\TOKENBUY
GOTO : ExcelWindow
ENDIF
ENDIF
ENDIF
GOTO : PageLogout
LABEL : Level
DELAY : 1000
COMMENT : pb === simbol bintang atas kanan--20250822
REPEAT : 15 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk2mAAAAAAAAADYAAAAoAAAABAAAAAcAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA0nlA/7guA/+4LgP/0npA////tv/0353/9OCd////tv///8D////A////wP///8D////M////zP///8z////M////1////9f////X////1////+P////j////4////+P/3n1a////7f///+3/3n1a/w== : 0 : 0 : 0 : 
EXIT LOOP
ENDIF
DELAY : 550
ENDREPEAT
COMMENT : ad === shop
IF IMAGE : Qk3OBAAAAAAAADYAAAAoAAAAMQAAAAYAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAgWp+//Tdsf/08/H/9PPx/5bI8f+Wamn/lsjG/5Zqaf/088b/9PPx//Tz8f+Bstv/tH9p//Tz2/+03fH/gWp+//Tdsf/08/H/9PPx/2yUxv/JlGn/9PPx//Tz8f/J8/H/bGqT//TIk/+03fH/bGp+//TIk//08/H/9PPx//Tz8f/08/H/9PPx/4Gy2/+0f2n/9PPb//Tz8f/08/H/bJTG/8mUaf+WyPH/lmpp//Tzxv/08/H/9PPx/4Gy2/+0f2n/9PPb/4Fqfv/03bH/9PPx//Tz8f+03fH/gWp+/8ndsf9sapP/tH9p//Tz2//08/H/gbLb/7R/af/089v/tN3x/4Fqfv/03bH/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/yfPx/2xqk//0yJP/lsjx/5Zqaf/088b/9PPx//Tz8f/08/H/9PPx//Tz8f+Bstv/tH9p//Tz2//08/H/9PPx/4Gy2/+0f2n/yfPb/2xqk/+0f2n/9PPb//Tz8f+Bstv/tH9p//Tz2/+Ban7/9N2x//Tz8f/08/H/tN3x/4Fqfv/03bH/3vPx/2x/sf9samn/bGpp/2xqaf+0f2n/9PPb/7Td8f+Ban7/9N2x//Tz8f/08/H/bJTG/8mUaf/08/H/9PPx/8nz8f9sapP/9MiT/5bI8f9samn/bGpp/2xqaf9samn/bGpp/2xqaf/0yJP/gbLb/7R/af/089v/9PPx//Tz8f+Bstv/tH9p//Tz2//e8/H/bH+x/2xqaf9samn/bGpp/7R/af/089v/gWp+//Tdsf/08/H/9PPx/5bI8f+Wamn/9PPG//Tz8f/08/H/9PPx//Tz8f+Bstv/tH9p//Tz2/+03fH/gWp+//Tdsf/08/H/9PPx/2yUxv/JlGn/9PPx//Tz8f/J8/H/bGqT//TIk//J8/H/gWqT//Tdsf/08/H/9PPx/8nz8f9sapP/9MiT/4Gy2/+0f2n/9PPb//Tz8f/08/H/bJTG/8mUaf/08/H/9PPx//Tz8f/08/H/9PPx/4Gy2/+0f2n/9PPb/2xqfv+0f2n/9PPb//Tz8f9slMb/yZRp//Tz8f+BlMb/9N2x//Tz8f/e8/H/bH+x/8mUaf/08/H/tN3x/4Fqfv/03bH/9PPx//Tz8f9slMb/yZRp//Tz8f/08/H/yfPx/2xqk//0yJP/9PPx/2yUxv/JlGn/9PPx//Tz8f+WyPH/lmpp//Tzxv+Bstv/bGpp//TIk//08/H/tN3x/2xqfv/0yJP/9PPx/4GUxv/03bH/9PPx/97z8f9sf7H/yZRp//Tz8f+Ban7/lrKx/2xqaf9samn/tH9p//Tz2//08/H/bJTG/2xqaf9samn/bGpp/7R/af/089v/yfPx/2xqk/9samn/bGpp/2xqaf99kHr/bGpp/2xqaf9samn/lmpp/8nzxv9sapP/9MiT//Tz8f/08/H/bJTG/2xqaf9samn/gWpp//Tdsf/08/H/gbLb/7R/af9slLH/bGpp/2xqaf/JlGn/9PPx//Tz8f9slMb/bGpp/2xqaf9samn/tH9p//Tz2//08/H/ : 0 : 0 : 0 : 
SET CLIPBOARD : LEVEL : 0 : 
DELAY : 250
IF IMAGE : Qk3KBQAAAAAAADYAAAAoAAAAMwAAAAcAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAACgUG/wkGAf8AAAD/BAAF/xkSNf+bltL/rK/+/6er//+npv//qKj//6et//+iqfr/pKX5/6+t+P+4sen/mpWz/zo6Ov8AAAD/AAAC/wAADP8AABj/nJzM/7Kw7P+3s/X/s6/y/7Ox7/+xtOr/sbPs/62x8P+rrfj/qan//6up//+rq/3/raz6/6ur/f+trfj/tLDs/6uiyP9mWWX/DQAA/wEAAP8AAAr/AAAd/52cx/+unrj/VEhQ/wAEA/8AAwD/AAYA/wAFAP8DAgD/AAAA/wAAAP8EAAD/AwAD/wMBDf8rK07/fn/F/6en//+opP//qan//6et//+dpPX/pqf7/7Kv+/+7s+v/nZe1/z07QP8AAAD/AQIA/wAABP8AAAf/AAAK/wAADf8AAA//AAAP/wAADf8AAAz/AAAQ/wAAHf8uMnH/lJTt/6yp//+qqf7/rKr6/6qq/P+srPf/s6/r/6mgyf9lWGX/DAAA/wAAAP8AAAf/AAAa/6Chx/+Lf43/DgUE/wAAAP8AAgD/AAEE/wAAAP8GAgL/AAAI/wAACf8HBAX/BAQA/wMGA/8AAAz/BAc7/4GBzP+mpPr/qan//6iu//+nrf7/p6j8/7Ow/P+8tOz/npe4/zw8Qv8AAgD/AgQA/wIDAf8AAAD/AAAA/wAAAP8AAAL/AAAC/wAAAP8AAQD/AAAE/wAAE/8uNWv/lJTt/62p//+qqf7/rKr6/6qq/P+sq/n/s67s/6mgyf9lWGX/DAAA/wMAAP8AAAn/AAAS/5iYuP9kXWP/CAQA/wIIA/8AAQb/AAAS/3RyjP8KAAj/AAAI/wAABP8BAgD/AwMA/wAAAP8AAQf/AAAE/x4mUv+Rkdz/pqb+/6et//+nrf7/qKn+/7Kv+/+7s+v/npe4/zs6Qf8AAQD/AQMA/wECAP8AAAD/AAAC/wEABP8DAAT/BQAE/wMAAP8AAQD/AAAA/wAAEP8uN2j/lJXr/6qp//+rqv//rav7/6ur/f+trPr/tK/u/6uiyv9mWWb/CwAA/wQAAP8AAAf/AAAO/4aFnP8YGRv/AAMA/wAAAP8AAAD/Skt9/5mTxv9WSV3/qrDV/5CTq/9jY2r/AAAA/wUFA/8ABAP/AAQJ/wAAGf9/fcT/pKP8/6Wr//+or///qKn+/7Kv+/+7s+v/npi3/zs7QP8AAQD/AQMA/wEBAf8AAAX/AAAM/wAAEP8AABL/AQAS/wAAD/8AAAr/AAAN/wAAGv8uNG7/lJXr/6yp//+rqv//rav7/6uq//+trPr/tK/u/6uiyv9mWWb/CwAA/wUBAP8AAAD/AgAM/2Beav8AAAD/AAIA/wAAAv8AABH/iYrL/6yn7f+Lf53/rq30/7q26/+yqMf/cWh3/wEAA/8BAQH/AQAE/wAAFv9ZVZ3/n5/3/6Op/P+or///qav//7Kv+/+7s+v/n5m4/zs8Pv8AAQD/AQIA/wAABv8AAA//pp/J/7qw6v+7svX/ta/y/7Ow8P+xsu3/r7Lv/62w8/+rrPv/q6f//62n//+tqv//rav9/6uq//+trPr/tK/u/6uhy/9mWGj/DQAA/wcBAP8DAAD/BgIC/wMBAf8AAAL/AAAI/wIAGf9QTX7/oaLv/7Kw+f+nncH/rKn+/7yz9/+/sdr/joGV/wMAA/8BAgD/AwAD/wAAE/9AO4D/kZHp/6Ko+/+psP//qav//7Kv+/+7s+v/n5m4/zs8Pv8AAgD/AQIA/wAACP8AABT/opzP/7Ss9P+1rf//ran//6up//+pq///qav//6mq//+pqf//qaf//62p//+tqv//rav9/6uq//+tq/v/tK7v/6uhy/9mWGj/DQAB/wcBAP8FAgD/BQIA/wMCAP8AAAD/AgAT/wAAI/+PiMv/pqX3/7Oz/v+5s+D/ : 0 : 20 : 0 : 
COPY FILE : C:\Ssc\X : C:\Ssc\PREMIUM
ELSE
IF IMAGE : Qk1WBwAAAAAAADYAAAAoAAAAOQAAAAgAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAABwAB/wMACP8IAAn/w7Ov/+3Ttf/72q3//9mt///aqv//3aX//d+i//nhof/54aH/++Gh//vgov/+36b//t+m//7eqP/+3qj//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q///dqv//3ar//92q///dqv//3ar//92q///dqv//3ar//92q///dqv//3ar//92q///frP/32Kf/0riK/11MJv8PCAD/CQQA/wcAAf8LAAP/wbCs/+rTxf/y2rz/BwEA/wMABv8GAAn/vbKy/+PSu//x1rj/9da4//nWtf/52LL/99qv//Pcrf/z3K3/7tWl//nbrP/83qr//t6o///fpv//36b//t6o//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q///dqv//3ar//92q///dqv//3ar//92q///dqv//3ar//92q///dqv/+3Kv//tyr///frv/12Kj/0LiM/11LJ/8TBwD/DQUA/wsAAP8LAAH/v7Gs/+TTyP/s2ML/BQMA/wEAA/8AAAb/AQAD/wkDAP8NBAD/EQIA/xUAAP8ZAAD/GQAA/xgAAP9iSD//3L+v//TTu//62bP//tyr///fpf//4KP//t6o//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q///dqv//3ar//92q///dqv//3ar//92q///dqv//3ar//92q//7cq//83K3/+tyu//resv/v163/zLaR/11KKf8VBwD/EQUA/w8CAP8PAQD/DwIA/w8CAP8RAwD/BwMA/wEBAf8AAQP/AAED/wUBAP8HAgD/CQEA/w0AAP8RAAP/FQAD/xIAA/9cREj/1bi2//DQwf/42Lb//tyr///go///4aL//9+m//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q///dqv//3ar//92q///dqv//3ar//92q///dqv//3ar//92q//7cq//83K3/+Nuw//betP/r1rD/yrWU/1tJLP8XBwD/EwUA/xEDAP8PAgD/DQIA/w0CAP8NAgD/BwMA/wMCAP8CAgL/AwEB/wsCAP8NAwD/DwIA/xECAP8VAQD/FwAA/xQAAP9cSEL/1r60/+/Tv//42rP//N6q///go///4KP//96o//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q///dqv//3ar//92q///dqv//3ar//92q///dqv//3ar//92q//7cq//63K3/9tyw//bdtv/r1bL/yLWW/1tJLP8XBwD/EwUA/w8DAP8NAgD/CwIA/wsCAP8NAgD/BwMA/wMCAP8CAgL/BwIA/xEDAP8XBAD/FwYA/xcGAP8ZBQD/GQQA/xgCAP9gSjv/38Wz//HWuv/427D//N6q///fpf//36X//96o//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q///dqv//3ar//92q///dqv//3ar//92q///dqv//3ar//92q//7cq//63K3/+Nyu//betP/t1q//yraS/1tJLP8XBwD/EwUA/w8DAP8NAgD/CwEA/w0BAP8RAwD/BQMA/wEBAf8CAgL/ubOr/+3awv/u1bX/8tq1//Datf/u2rb/7ti6//DXu//y17v/6Muw//XXtf/73bD//96r///fqf//3qn//92q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q///dqv//3ar//92q///dqv//3ar//92q///dqv//3ar//92q//7dqv/83av/+t2r//rfr//x2Kr/zreO/19LJ/8XBgD/EwQA/w8CAP8NAQD/wbKw/+bUzv/s18T/BQEA/wAABP8CAQb/ubOr//Hcvf/y2K3/9t2t//Terf/y3LD/8tuz//jZtf/62LX/9dGu//vYsf/93LD//96s///drP//3qv//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q//7dqv/+3ar//t2q///dqv//3ar//92q///dqv//3ar//92q///dqv//3ar//92q///dqv/+3ar//N6q//zgrP/z2af/0riM/2FJKf8XBQD/EQMA/w0CAP8PAQD/xbGw/+7Uyv/22b7/ : 0 : 20 : 0 : 
COPY FILE : C:\Ssc\X : C:\Ssc\FREE
ELSE
IF FILE EXISTS : C:\*LBP*
GOTO : Level
ENDIF
ENDIF
ENDIF
Mouse : 690 : 350 : Click : 0 : 0 : 0
DELAY : 50
Mouse : 690 : 350 : Click : 0 : 0 : 0
DELAY : 50
Mouse : 690 : 350 : Click : 0 : 0 : 0
DELAY : 100
Keyboard : ShiftLeft : KeyDown
DELAY : 50
Keyboard : Right : KeyPress
DELAY : 50
Keyboard : Right : KeyPress
DELAY : 50
Keyboard : Right : KeyPress
DELAY : 50
Keyboard : ShiftLeft : KeyUp
DELAY : 50
Keyboard : ControlLeft : KeyDown
DELAY : 50
Keyboard : C : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 500
IF CLIPBOARD EQUALS : LEVEL : 0 : 0
Keyboard : ControlLeft : KeyDown
DELAY : 50
Keyboard : C : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 500
ENDIF
IF CLIPBOARD EQUALS : LEVEL : 0 : 0
Keyboard : ControlLeft : KeyDown
DELAY : 50
Keyboard : C : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 500
ENDIF
IF CLIPBOARD EQUALS : LEVEL : 0 : 0
GOTO : PageLogout
ENDIF
COPY FILE : C:\Ssc\X : C:\Ssc\PASTELEVEL
GOTO : ExcelWindow
ENDIF
GOTO : PageLogout
LABEL : Topup
DELAY : 1000
COMMENT : pb === logout button--20250501
REPEAT : 15 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk0+AQAAAAAAADYAAAAoAAAABgAAAAsAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAZmZm/2ZmZv9mZmb/ZmZm/2ZmZv9mZmb/ZmZm/2ZmZv9mZmb/ZmZm/2ZmZv9mZmb/f0o//2ZmZv9mZmb/ZmZm/2ZmZv9/ST7/hkI0/2hkY/9mZmb/ZmZm/2hkY/+GQjT/dlJL/2ZmZv9mZmb/ZmZm/2ZmZv92Ukv/ZmZm/2ZmZv9mZmb/ZmZm/2ZmZv9mZmb/ZmZm/2ZmZv9mZmb/ZmZm/2ZmZv9mZmb/ZmZm/2ZmZv9mZmb/ZmZm/2ZmZv9mZmb/ZmZm/2ZmZv9mZmb/ZmZm/2ZmZv9mZmb/blxZ/2ZmZv9mZmb/ZmZm/2ZmZv9uXFn/gkU4/29bV/9nZGP/Z2Rj/29bV/+CRTj/ : 0 : 0 : 0 : 
EXIT LOOP
ENDIF
DELAY : 550
ENDREPEAT
COMMENT : ad === topup
IF IMAGE : Qk2KAQAAAAAAADYAAAAoAAAAEQAAAAUAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAgWp+//Tdsf/08/H/9PPx/97z8f9sf7H/9MiT/7Td8f+Ban7/9N2x//Tz8f/08/H/lsjx/5Zqaf/088b/bJTG/8mUaf9slMb/tH9p//Tz2//08/H/gbLb/5Zqaf/088b/tN3x/2xqfv/JlGn/9PPx/97z8f9sf7H/yZRp//Tz8f9slMb/yZRp//Tz8f9slMb/bGpp/2xqaf+Wamn/9PPG//Tz8f+03fH/gWp+/5aysf9samn/bGpp/5Zqaf/088b/9PPx/2yUxv/JlGn/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f+0f2n/9PPb//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx//Tz8f/08/H/9PPx/w== : 0 : 0 : 0 : 
IF IMAGE : Qk3uAQAAAAAAADYAAAAoAAAAFgAAAAUAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA2u7u/4iUsf/HoYj/7u7u/+7u7v/u7u7/7u7u/7Ha7v+UiJT/7tqx/+7u7v+Iocf/sZSI/+7u2v/u7u7/7u7u/+7u7v/u7u7/7u7u/7Ha7v+IiJT/4b6e/9ru7v+IlLH/vp6I/+Hh4f/h4eH/4eHh/+Hh4f+uzuH/lIiR/+7asf/u7u7/iKHH/66RiP/h4c7/4eHh/+Hh4f/q5OH/7u7u/+7u7v+x2u7/iIiU/4iIiP/a7u7/iJSx/4iIiP+IiIj/iIiI/4iIiP+IiIj/iIiI/5SIiP/u2rH/7u7u/4ihx/+IiIj/iIiI/4iIiP+IiIj/x6GI/+7u7v/u7u7/sdru/4iIlP/ux6H/2u7u/4iUsf/HoYj/7u7u/+7u7v/u7u7/7u7u/7Ha7v+UiJT/7tqx/+7u7v+Iocf/sZSI/+7u2v/u7u7/7u7u/+7u7v/u7u7/7u7u/7Ha7v+IiJT/7seh/9ru7v+IlLH/x6GI/+7u7v/u7u7/7u7u/+7u7v+x2u7/lIiU/+7asf/u7u7/iKHH/7GUiP/u7tr/7u7u/+7u7v/u7u7/7u7u/+7u7v+x2u7/iIiU/+7Hof8= : 1 : 0 : 0 : 
Mouse : 0 : 0 : Click : 0 : 1 : 0
ELSE
Mouse : 1016 : 864 : Click : 0 : 0 : 0
ENDIF
DELAY : 100
PASTE
DELAY : 500
Keyboard : Tab : KeyPress
DELAY : 500
Keyboard : Enter : KeyPress
REPEAT : 5 : 0 : 0 :  : 0 : 0
DELAY : 1500
IF IMAGE : Qk3GAQAAAAAAADYAAAAoAAAAFAAAAAUAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA/fr6/9ukof+1Rj//tkc//7VGP//z4N//9+vq/8l2cP/it7T//fr6//DY1//9+vr/58LA/7lQSf+1Rj//tkc//7VGP//bpKH//fr6///////9+vr/26Sh/7VGP/+1Rj//tUY///Pg3//36+r/yHVw/+K3tP/9+vr/26Wh/+vNy//+/Pz/5Lq4/7VGP/+1Rj//tUY//9ukof/9+vr/4re0//36+v/bpKH/tUY//7ZHP/+1Rj//8+Df//fr6v/JdnD/4re0//36+v/bpKH/wmVe/+3S0f/9+Pj/26aj/7ZHP/+1Rj//26Sh//36+v/jt7T//fr6/+CysP/QiYX/z4eC/8FkXv/z4N//9+vq/8h1cP/it7T//fr6/9ukof+1Rj//wWRe//Ld3P/9+Pj/26Wh/7VGP//bpKH//fr6/+bBv//////////////////9+vr/26Sh//Pg3//36+r/yHVw/+K3tP/9+vr/2qSh/7VGP/+1Rj//x3Rv//Ph4P/78/P/1ZWR/9ukof/9+vr//////w== : 0 : 0 : 0 : 
COPY FILE : C:\Ssc\X : C:\Ssc\GAGALTOPUP
GOTO : ExcelWindow
ENDIF
IF IMAGE : Qk22AQAAAAAAADYAAAAoAAAAGAAAAAQAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA+bCh/89wZv/CXVT/3od7//y2pv/tn5D/skQ+/+2ekP/6sqL/+7Sk/++hkv+2S0X/s0U//7JEPv/bgnb//ben/9+JfP/AWlP/0XRp//asnf/5sqH/wFpT/8NeVv/snY//86iZ//+5qP/9t6f/86iZ//myof/snY//s0U//+2fkP/0qZn/3YZ6//y2pv/dhXr/skU+/7NFP/+1SUP/55WH//23p///uaj/96+e//Spm//5sKH/xGBY//Gml//0qZv/ymlf/8BaU//AWlP/1ntw//y1pf/agXX/skQ+/+2ekP/0qZn/u1JK/9yFef/8tqb/2H90/7JEPv+yRD7/yWde/8JdVf/AWlP/yGdd//Spmv/uoJL/u1NL//OnmP/xppf/8aaX//65qP//u6r//LWk/+KOgf+0SUP/skQ//+2ekP/0qZn/uVBJ/7FFPv/jj4L//LWl/89xaP+yRD7/44+C//y2pv//u6r//rmo/++ik//AWlL/skU//8trYv/3r57/ : 0 : 0 : 0 : 
COPY FILE : C:\Ssc\X : C:\Ssc\BERHASILTOPUP
GOTO : ExcelWindow
ENDIF
IF IMAGE : Qk3WAgAAAAAAADYAAAAoAAAADgAAAAwAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA//////j6//+erP//X3P//19z//9fc///X3P//19z//9fc///X3P//19z//+erP//+Pr////////4+v//ipn//19z//9fc///nqz//9zm///4+v//+Pr//9zm//+erP//X3P//19z//+Kmf//+Pr//56s//9fc///d4f//+Ho///////////////////////////////////h6P//d4f//19z//+erP//Wnr//1p6///h6P/////////////p7v//Wnr//1p6///p7v/////////////h6P//Wnr//1p6//9aev//nqz///////////////////j6//9aev//Wnr///j6//////////////////+erP//Wnr//1eA///c5v///////////////////////////////////////////////////////9zm//9XgP//V4D///j6////////////////////////g6L//4Oi////////////////////////+Pr//1eA//9QiP//+Pr///////////////////////9bh///W4f////////////////////////4+v//UIj//1CI///c5v///////////////////////1CI//9QiP///////////////////////9zm//9QiP//UIj//5S7///////////////////4+v//UIj//1CI///p7v//////////////////lLv//1CI//9QiP//UIj//+Ho//////////////j6//9QiP//UIj///j6/////////////+Ho//9QiP//UIj//5S7//9QiP//aZv//+Ho///////////////////////////////////h6P//aZv//1CI//+Uu/// : 0 : 0 : 0 : 
COPY FILE : C:\Ssc\X : C:\Ssc\GAGALTOPUP
GOTO : ExcelWindow
ENDIF
ENDREPEAT
ENDIF
GOTO : PageLogout
LABEL : Cash
DELAY : 1000
COMMENT : pb === simbol bintang atas kanan--20250822
REPEAT : 15 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk2mAAAAAAAAADYAAAAoAAAABAAAAAcAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA0nlA/7guA/+4LgP/0npA////tv/0353/9OCd////tv///8D////A////wP///8D////M////zP///8z////M////1////9f////X////1////+P////j////4////+P/3n1a////7f///+3/3n1a/w== : 0 : 0 : 0 : 
EXIT LOOP
ENDIF
DELAY : 550
ENDREPEAT
COMMENT : ad === battepass
IF IMAGE : Qk1+AAAAAAAAADYAAAAoAAAACQAAAAIAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA+8hD//vIQ//7yEP//MlD///LQ//+y0P//MpD//vIQ//7yEP/98VC//fFQv/3xUL/+sdD//7LQ//+y0P/+shD//fFQv/3xUL/ : 1 : 20 : 0 : 
SET CLIPBOARD : CASH : 0 :  
Mouse : C25 : C2 : Click : 0 : 0 : 0
DELAY : 64
Mouse : 0 : 0 : Click : 0 : 1 : 0
DELAY : 64
Mouse : 1098 : 275 : Click : 0 : 1 : 0
DELAY : 64
Mouse : 1098 : 275 : Click : 0 : 1 : 0
DELAY : 100
Keyboard : ControlLeft : KeyDown
DELAY : 50
Keyboard : C : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 500
IF CLIPBOARD EQUALS : CASH : 0 : 0
Keyboard : ControlLeft : KeyDown
DELAY : 50
Keyboard : C : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 500
ENDIF
IF CLIPBOARD EQUALS : CASH : 0 : 0
Keyboard : ControlLeft : KeyDown
DELAY : 50
Keyboard : C : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 500
ENDIF
IF CLIPBOARD EQUALS : CASH : 0 : 0
GOTO : PageLogout
ENDIF
COPY FILE : C:\Ssc\X : C:\Ssc\PASTECASH
GOTO : ExcelWindow
ENDIF
GOTO : PageLogout
LABEL : Password
DELAY : 1000
COMMENT : pb === logout button--20250501
REPEAT : 15 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk2uAAAAAAAAADYAAAAoAAAAAwAAAAoAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAAAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//BQSm/wAA//8AAP//CAZ7/wAA//8AAP//AQHw/wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD5/wAA//8AAP// : 0 : 30 : 0 : 
EXIT LOOP
ENDIF
DELAY : 550
ENDREPEAT
COMMENT : ad === info
IF IMAGE : Qk1WAQAAAAAAADYAAAAoAAAAGAAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA89yw/8jy8P9sapP/lmpp//Pyxf/z8vD/bJTF/8iUaf/z8vD/s9zw/4Fqfv/z3LD/8/Lw/8jy8P9sapP/3bJ+//Py8P/d8vD/bH+w/8iUaf/z8vD/8/Lw//Py8P/z8vD/89yw/8jy8P9sapP/yMeT/2xqk/9samn/lmpp//Pyxf/I8vD/bGqT/2xqaf9samn/bGpp//PHk//I8vD/bGqT/2xqaf9samn/yJRp//Py8P/z8vD/8/Lw//Py8P/z8vD/8/Lw//Py8P/z8vD/8/Lw//Py8P/z8vD/8/Lw//Py8P/z8vD/s9zw/4Fqfv/z3LD/8/Lw//Py8P/z8vD/8/Lw//Py8P/z8vD/8/Lw//Py8P/z8vD/8/Lw//Py8P/z8vD/ : 0 : 0 : 0 : 
COMMENT : wb === password tidak sesuai
IF IMAGE : Qk0mAQAAAAAAADYAAAAoAAAAFAAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAArOr//yQhXv8kISD/gyEg////zv+Dzv//rF8g////6v//////z////4Mhgf///87/6v///yRfq/8kISD/JCEg/yQhIP//zoH/rOr//6xfXv9hIYH//+qr/////////////////4PO//+sXyD////q///////P////gyGB////zv//////////////////////JILO///Ogf+s6v//rF9e/4Mhgf///87//////4PO////zoH/g87//6xfIP///+r//////8////+DIYH////O/////////////////+r///8kX6v//86B/6zq//+sX17/ : 1 : 0 : 0 : 
GOTO : PageLogout
ENDIF
COMMENT : pb === masukkan password
REPEAT : 15 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk06AQAAAAAAADYAAAAoAAAADQAAAAUAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAFRC9/xUQvf8VEL3/FRC9/xUQvf88L0L/Rzgi/y8laf8VEL3/LyVp/0c4Iv8fGJ7/LCNz/xUQvf8VEL3/FRC9/xUQvf8VEL3/RDYp/0c4Iv9HOCL/LyVp/xUQvf8vJWn/Rzgi/yEalv8VEL3/FRC9/xUQvf8VEL3/FRC9/0Q2Kf9HOCL/IRqW/0c4Iv8vJWn/FRC9/y8laf9HOCL/FRC9/xUQvf8VEL3/FRC9/xUQvf86LUn/Rzgi/yohef8cFqf/Rzgi/y8laf8VEL3/LyVp/ywjc/8VEL3/FRC9/xUQvf8VEL3/JB2M/0c4Iv9HOCL/KiF5/yEalv9HOCL/LyVp/xUQvf8= : 1 : 20 : 0 : 
Mouse : C-200 : C0 : Click : 0 : 0 : 0
GOTO : NewPW
ENDIF
DELAY : 500
ENDREPEAT
Mouse : 690 : 500 : Click : 0 : 0 : 0
LABEL : NewPW
DELAY : 250
PASTE
DELAY : 100
Keyboard : Enter : KeyPress
DELAY : 1000
COMMENT : ab === info view
REPEAT : 5 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk1iAQAAAAAAADYAAAAoAAAAGQAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAyZRp//Tz8f+Bstv/yZRp//Tz8f/J8/H/bGqT//TIk/+WyPH/bGpp/2xqaf9samn/bGpp/2xqaf9samn/9MiT/4Gy2/+0f2n/3vPb/4F/sf/e3bH/bH+x//TIk/+WyPH/tH9p//TIk//08/H/tN3x/4Fqfv/03bH/yfPx/2xqk//0yJP/yfPx/4Fqk//03bH/9PPx//Tz8f/J8/H/bGqT//TIk/9slMb/3rJ+//Tz8f+Bstv/lpR+/5Zqfv/088b/tN3x/5Zqfv/088b/9PPx/97z8f9sf7H/3rJ+/8nz8f9sapP/9MiT//Tz8f9slMb/yZRp//Tz8f/08/H/lsjx/5Zqaf/J88b/bGqT//TIk//08/H/lsjx/2xqaf/JlGn/9PPx/97z8f9sf7H/ : 0 : 0 : 0 : 
EXIT LOOP
ENDIF
DELAY : 600
ENDREPEAT
COMMENT : pb === mata password
IF IMAGE : Qk2eAAAAAAAAADYAAAAoAAAADQAAAAIAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAFRC9/xUQvf8VEL3/RDYo/0c4Iv8hGpj/Rzgi/y8laf8VEL3/LyVp/0c4Iv9HOCL/RDYo/xUQvf8VEL3/FRC9/zotSf9HOCL/KiF5/x0WpP9HOCL/LyVp/xUQvf8vJWn/Rzgi/zwvQv8= : 0 : 20 : 0 : 
DELAY : 3000
ENDIF
COMMENT : pb === AGREE
REPEAT : 5 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk22AAAAAAAAADYAAAAoAAAAEAAAAAIAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAAAAb/wAAAP8CGAD/BMGp/wBUov8AAAD/AAAA/wAAAP8BDAD/BJBz/wXC2f8Ewdn/AFSi/wIYAP8Fwqn/BcHZ/wSkuf8Fpbn/BKS5/wXE1f8AVaT/AhIA/wOMgv8Ek6X/AEl7/wIYBv8FqpD/BcTc/wBVpP8AAAD/AAAA/wAAAP8= : 0 : 20 : 0 : 
EXIT LOOP
ENDIF
DELAY : 600
ENDREPEAT
DELAY : 500
IF FILE EXISTS : C:\*VERIF*
ELSE
GOTO : NewPwrd
ENDIF
COMMENT : pb === email dapat diganti / edit-20250110
REPEAT : 5 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk3WAgAAAAAAADYAAAAoAAAAGAAAAAcAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAAa/m/wE+T/8Baoj/ADJA/wFEMv8Dr6X/A8jm/wLI5v8Bicn/ADJH/wE4Of8BXWv/Aksr/wPI0P8DyOb/AZbQ/wArQP8CiV3/Asjm/wGJyf8AMkf/ATg5/wFda/8CSyv/Aa/m/wAZT/8Cooj/A8jm/wGP0P8CSzn/A8jQ/wLB5v8BJWT/A7We/wLI5v8Adrr/Aksc/wPI0P8CyOb/AFGl/wKca/8DyOb/AsHm/wElZP8DtZ7/Asjm/wB2uv8CSxz/Aa/n/wEfT/8DyLP/A8jm/wLI5v8BK3r/A7ul/wGv5v8BOE//A8jC/wPI5v8BnOb/Aksj/wPI0P8CyOb/AFGe/wOigf8DyOb/Aa/m/wE4T/8DyML/A8jm/wGc5v8CSyP/Aa/n/wEyT/8DycL/A8jm/wLI5v8BOI//A6+W/wGv5v8BPkf/A8jC/wPI5v8Boub/Aksy/wPI0P8CyOb/AFGe/wOigf8DyOb/Aa/m/wE+R/8DyML/A8jm/wGi5v8CSzL/Aa/n/wEfT/8DybT/A8nn/wLC5/8BK3r/A7ul/wGv5v8BPkf/A8jC/wPI5v8Boub/Aksy/wPI0P8CyOb/AFGe/wOigf8DyOb/Aa/m/wE+R/8DyML/A8jm/wGi5v8CSzL/Aa/n/wAZT/8Co4H/A8nn/wGQ0f8CSzL/A8jQ/wGv5v8BPkf/A8jC/wPI5v8Boub/Aksy/wPI0P8CyOb/AFGe/wOigf8DyOb/Aa/m/wE+R/8DyML/A8jm/wGi5v8CSzL/Aa/n/wEyT/8BaoH/ADJA/wFFMv8Dr6b/A8nn/wGv5/8BPkf/A8jC/wPI5v8Boub/Aksy/wLI0P8AUZb/AAYr/wEyK/8Clnr/Aa/m/wE+R/8DyML/A8jm/wGi5v8CSzL/ : 0 : 20 : 0 : 
COPY FILE : C:\Ssc\X : C:\Ssc\POLOS
EXIT LOOP
ELSE
COMMENT : pb === Email tidak dapat diganti =PREMIUM=
IF IMAGE : Qk0WAQAAAAAAADYAAAAoAAAADgAAAAQAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAFn+u/3ttb//w9dv/Fqzb/xZtb/8VbG7/2sdu/73o+v+uzM3/rszM/8vMzP/E9fH/FWus///nyP+u7Pb/e22g///12/+u6Pr/Fn+g/xZtb//ax27/mOP6/xVsgP8VbG7/tZVu/8T18f8VbK3//+fI/8T16P97ba7/8PXb/9ra5P/3+vb/oOP6/3t+bv/38db/9/r6//f6+v/p+vr/QLDa/xVsbv//6Mj/xPXo/xZtrv8WbW//Fm1v/xZtb/8WbW//Fm1v/xZtb/8WbW//Fm1v/xZtb/8VbG7/FWxu/xVsbv8= : 0 : 25 : 0 : 
COPY FILE : C:\Ssc\X : C:\Ssc\VERIF
EXIT LOOP
ENDIF
ENDIF
DELAY : 500
ENDREPEAT
IF FILE EXISTS : C:\*VERIF*
IF FILE EXISTS : C:\*PASSWORD*
GOTO : NewPwrd
ENDIF
GOTO : ExcelWindow
ENDIF
LABEL : NewPwrd
COMMENT : pb === Edit Password--20240325
REPEAT : 5 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk0uAgAAAAAAADYAAAAoAAAAFQAAAAYAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAAADo/xcH//8kGHf/AAyk/wAA//8kEtn/JBgO/yQYDv8fFw3/AAfC/woA//8kFcL/FxUO/wAA7/8XB///JBh3/yQYDv8kGA7/GRcO/wAA6P8XB///AADZ/xcH//8kGHf/AAyk/wAA//8hEeD/IRZg/yEWYP8QEH7/AAD3/xYH//8kGHf/FxUO/wAA7/8XB///JBh3/yQYDv8kGA7/HBgO/wAA2f8XB///AADZ/xcH//8kGHf/AAyk/wAA//8AAP//AAD//wAA//8AAP//BwD//yER2f8kGA7/FxUO/wAA7/8XB///JBh3/yQYDv8kGA7/HBgO/wAA2f8XB///AADZ/xcH//8kGHf/AAyk/wAA//8bDuj/GxKs/xsSrP8UEKv/AALv/xIC//8kGKT/FxUO/wAA7/8XB///JBh3/yQYDv8kGA7/HBgO/wAA2f8XB///AADZ/xcH//8kGHf/AAyk/wAA//8kEtn/JBgO/yQYDv8fFw3/AAfC/xIA//8kGKT/FxUO/wAA7/8XB///JBh3/yQYDv8kGA7/HBgO/wAA2f8XB///AADo/xcH//8kGHf/AAyk/wAA//8jEdn/IxcN/yMXDf8eFw3/AAfC/xIA//8kGKT/FxUO/wAA7/8XB///JBh3/yQYDv8kGA7/GBYs/wAA6P8XB/// : 1 : 25 : 0 : 
Mouse : 0 : 0 : LeftButtonDown : 0 : 1 : 0
DELAY : 50
Mouse : 0 : 0 : LeftButtonUp : 0 : 1 : 0
DELAY : 50
Keyboard : Tab : KeyPress
DELAY : 50
Keyboard : Enter : KeyPress
GOTO : Isi_PW_Edit
ENDIF
DELAY : 550
ENDREPEAT
COMMENT : pb === email sudah diverifikasi
IF IMAGE : Qk2WAQAAAAAAADYAAAAoAAAAFgAAAAQAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAAAOg/woE7/8MBlj/DAZY/wwGWP8NBlj/DQcC/wADoP8LBO//DQcC/w0HAv8NBwL/BgUC/wgC//8NB3D/BARw/woD//8NBwL/DQcC/w0HAv8GBQL/CAL//wADoP8DAf//AwH3/wMB9/8DAff/CgT3/w0HAv8AA6D/CwTv/w0HAv8NBwL/DQcC/wYFAv8IAv//DQdw/wQEcP8KA///DQcC/w0HAv8NBwL/BgUC/wgC//8AA6D/CwTv/w0HAv8NBwL/DQcC/w0HAv8NBwL/AAOg/wsE7/8NBwL/DQcC/w0HAv8GBQL/CAL//w0HcP8EBHD/CgP//w0HAv8NBwL/DQcC/wYFAv8IAv//AAOg/wsE7/8NBwL/DQcC/w0HAv8NBwL/DQcC/wADoP8LBO//DQcC/w0HAv8NBwL/BQVJ/wgC//8NB3D/BARw/woD//8NBwL/DQcC/w0HAv8GBQL/CAL//w== : 0 : 20 : 0 : 
Mouse : C875 : C235 : Click : 0 : 0 : 0
LABEL : Isi_PW_Edit
DELAY : 1000
COMMENT : pb === Password [blue]
REPEAT : 15 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk3GAAAAAAAAADYAAAAoAAAAEgAAAAIAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAjzMQ/+/CVP8AR1D/HwAA/6dhFf+nejb/r3o2//e7XP8AYVj/AAAA/59UDP+nejb/p3o2//euS/9XgW3/VwAA/9+1R/+/Wjv/t3o2/+/IZf8AR1D/33oQ/7+udv+nejb/p3o2/0dUMv8AAAD/x1QA/8+7dv+nej//p3o2/2dhNv8AAAD/nwwA/7/CZf+HAB3/ : 0 : 0 : 0 : 
GOTO : ChangePw
ENDIF
DELAY : 500
ENDREPEAT
ENDIF
COMMENT : wb === login dibutuhkan
IF IMAGE : Qk1iAQAAAAAAADYAAAAoAAAAGQAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA6v///2Ffq///6qv/rOr//6xfXv///+r/g87//8+CIP///////////8////+DIYH/z//O/2Ehgf//6qv///////////8kgs7//86B/6zq//+sX17////q//////+Dzv//rF8g/+r///9hX6v//+qr/6zq//+sX17////q/4PO//9hISD//+qr//////+Dzv//rF8g/8//6v9hIYH//+qr////////////JILO///Ogf+s6v//rF9e////6v//////g87//6xfIP8kISD/YSEg///qq/+s6v//rF9e////6v+Dzv//rIIg/yRfq/8kISD/gyEg////zv/P////YSGB///qq////////////ySCzv/qzoH/JF+r/yQhIP8kISD/gyEg/4POzv+sXyD/ : 0 : 0 : 0 : 
GOTO : LoginError
ENDIF
ENDIF
GOTO : PageLogout
LABEL : ChangePw
DELAY : 500
COMMENT : pb === masukkan password lama - baru - baru
IF FILE EXISTS : C:\Ssc\COPYPW2
DELETE FILE : C:\Ssc\COPYPW2
SWITCH TO WINDOW : *POINT BLANK* : 0
DELAY : 500
SWITCH TO WINDOW : *POINT BLANK* : 0
DELAY : 500
Keyboard : Tab : KeyPress
DELAY : 250
PASTE
DELAY : 250
Keyboard : Tab : KeyPress
DELAY : 250
Keyboard : Tab : KeyPress
DELAY : 250
PASTE
DELAY : 100
Keyboard : Enter : KeyPress
GOTO : ButtonDaftar
ENDIF
IF IMAGE : Qk3GAAAAAAAAADYAAAAoAAAAEgAAAAIAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAjzMQ/+/CVP8AR1D/HwAA/6dhFf+nejb/r3o2//e7XP8AYVj/AAAA/59UDP+nejb/p3o2//euS/9XgW3/VwAA/9+1R/+/Wjv/t3o2/+/IZf8AR1D/33oQ/7+udv+nejb/p3o2/0dUMv8AAAD/x1QA/8+7dv+nej//p3o2/2dhNv8AAAD/nwwA/7/CZf+HAB3/ : 1 : 0 : 0 : 
Mouse : 0 : 0 : Click : 0 : 1 : 0
DELAY : 100
PASTE
DELAY : 50
Keyboard : Tab : KeyPress
DELAY : 50
COPY FILE : C:\Ssc\X : C:\Ssc\COPYPW2
GOTO : ExcelWindow
ENDIF
GOTO : PageLogout
LABEL : ButtonDaftar
COMMENT : pb === OK=daftar
IF IMAGE : Qk1WAQAAAAAAADYAAAAoAAAADAAAAAYAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA//////f///8/n+//AACZ///X2P//////AJ/v/wAAmf8AAJn/z4+l////+//f////98/S//////9vv/j/AACZ///X2P//////AJ/v/wAAmf+HH5n///fo//////9ft/X/77/F//////9vv/j/AACZ///X2P//////AJ/v/x8Amf/vv8X//////7/v//8AAMX/77/F//////9vv/j/AACZ///X2P//////1+f7/9/X7/////j/7////x9v5f8AAJn/77/F//////9vv/j/AACZ///X2P//////////////////////v+///wAAxf8AAJn/77/F//////9vv/j/AACZ///X2P//////V6/y/4dXvP//7+j//////1+39f8AAJn/ : 1 : 30 : 0 : 
Mouse : 0 : 0 : Click : 0 : 1 : 0
DELAY : 200
COMMENT : wb === password berhasil diubah
REPEAT : 9 : 0 : 0 :  : 0 : 0
IF IMAGE : Qk0aAQAAAAAAADYAAAAoAAAAEwAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAJILO///Ogf//////6v///yRfq/8kISD/JCEg/yQhIP8kISD/rF8g/6zq6v+sX17////q/+r///8kX6v/JCEg/yQhIP8kISD//86B/ySCzv//zoH//////+r///9hX6v//+qr////////////rOr//6xfXv+s6ur/rF9e////6v//////////////////////JILO///Ogf8kgs7//86B////////////g87//+qrXv///////////2Gr6v/qq17/rOr//6xfXv///+r/////////////////6v///yRfq///zoH/ : 0 : 0 : 0 : 
COPY FILE : C:\Ssc\X : C:\Ssc\SUKSES
GOTO : ExcelWindow
ENDIF
IF IMAGE : Qk0CAgAAAAAAADYAAAAoAAAAFwAAAAUAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA/////8////8kIYH/JCEg/yQhIP//zoH//////2Gr6v8kISD/JCEg/4OCIP+DIYH////O//////8kgs7/JCEg/yQhIP+Dgl7/rF9e////6v//////rOr//6xfXv/P////JCGB///Ogf///////////2GCzv+s16v/gyFe////zv//////g87//4MhIP///87/g87//4MhIP///87//////2Gr6v+sXyD////q//////+Dzv//JCEg/4PO///PgiD//////////////////////6zq//8kIV7//86B///////P////gyGB////zv8kgs7/6qte////////////rOr//6xfXv///+r//////ySCzv+DgoH/g87//yQhIP8kISD/JCEg/yQhIP8kISD//86B/6zq//8kIV7/JCEg/yQhIP+DISD////O/ySCzv/qq17///////////+s6v//rF9e////6v+s6v//gyFe/8//zv+Dzv//z4Ig/////////////////ySCzv//zoH/////////////////z////4Mhgf///87/JILO/+qrXv///////////6zq//+sX17////q/2Gr6v/qq17//////w== : 0 : 0 : 0 : 
Keyboard : Enter : KeyPress
DELAY : 550
GOTO : ButtonDaftar
ENDIF
DELAY : 500
ENDREPEAT
IF IMAGE : Qk32AAAAAAAAADYAAAAoAAAAEAAAAAMAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAHSMk/wAA3P8YCv//JiOD/wASrP8AAP//Ixnj/yMgb/8jIG//ERmK/wAA+P8YDP//JCOD/xcfJP8AAPH/Fwr//x0jJP8AANz/GAr//yYjg/8AEqz/AAD//wAA//8AAP//AAD//wAA//8IAP//Ixvc/yQjJP8XHyT/AADx/xcK//8cIyT/AADc/xgK//8mI4P/ABKs/wAA//8cFOr/HBqz/xwas/8VGbP/AAPx/xMD//8kI6z/Fx8k/wAA8f8XCv// : 1 : 30 : 0 : 
GOTO : ExcelWindow
ENDIF
ENDIF
COPY FILE : C:\Ssc\LOGIN : C:\Ssc\PWNEW
DELAY : 250
GOTO : PageLogout
LABEL : ExcelWindow
SWITCH TO WINDOW : Microsoft Excel* : 0
DELAY : 550
COMMENT : xc
IF IMAGE : Qk1OAQAAAAAAADYAAAAoAAAAIwAAAAIAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA////////////////////////////////////////////////gNT//1UAK////6r/qv///wAAVf//qlX/////////////////K4DU/6pVAP////////////////////////////////+A1P//VQAr////qv///////////////////////////////////////////////////////////6r///+AK1X////U//////8rgNT/gCsA////1P+q////AABV/1UAAP///6r///////////8rgNT/qlUA////////////qv///4ArVf///9T//////yuA1P+AKwD////U/////////////////////////////////w== : 1 : 0 : 0 : 
COMMENT : xc === ERROR
IF IMAGE : Qk12AAAAAAAAADYAAAAoAAAABAAAAAQAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAAAOH8/wDh/P8A4fz/AOH8/wDh/P8A4fz/AOH8/wDh/P8A4fz/AAAA/wAAAP8A4fz/AOH8/wAAAP8AAAD/AOH8/w== : 1 : 0 : 0 : 
Mouse : 0 : 0 : Click : 0 : 1 : 0
DELAY : 300
Keyboard : Enter : KeyPress
DELAY : 500
GOTO : ___START
ENDIF
Mouse : 0 : 0 : Click : 0 : 1 : 0
DELAY : 150
IF FILE EXISTS : C:\Ssc\COPYID
Keyboard : Home : KeyPress
ENDIF
IF FILE EXISTS : C:\Ssc\COPYPW*
Keyboard : Left : KeyPress
IF FILE EXISTS : C:\Ssc\COPYPW2
ELSE
Keyboard : Left : KeyPress
ENDIF
ENDIF
IF FILE EXISTS : C:\Ssc\PASTENICK
Keyboard : Right : KeyPress
Keyboard : Right : KeyPress
Keyboard : Back : KeyPress
ENDIF
IF FILE EXISTS : C:\Ssc\PASTEEXP
Keyboard : Tab : KeyPress
Keyboard : Tab : KeyPress
Keyboard : Tab : KeyPress
Keyboard : Tab : KeyPress
Keyboard : Tab : KeyPress
Keyboard : Tab : KeyPress
Keyboard : Tab : KeyPress
Keyboard : Tab : KeyPress
Keyboard : Back : KeyPress
ENDIF
IF FILE EXISTS : C:\Ssc\COPYLINK
Keyboard : Tab : KeyPress
Keyboard : Tab : KeyPress
Keyboard : Tab : KeyPress
Keyboard : Tab : KeyPress
DELAY : 100
ENDIF
IF FILE EXISTS : C:\Ssc\COPYVOUCHER
Keyboard : Tab : KeyPress
Keyboard : Tab : KeyPress
Keyboard : Tab : KeyPress
Keyboard : Tab : KeyPress
Keyboard : Tab : KeyPress
DELAY : 100
ENDIF
IF FILE EXISTS : C:\Ssc\TOKEN*
Keyboard : Tab : KeyPress
Keyboard : Tab : KeyPress
Keyboard : Tab : KeyPress
Keyboard : Tab : KeyPress
IF FILE EXISTS : C:\Ssc\TOKENBUY
TYPE TEXT : Tukar Token Berhasil
ENDIF
IF FILE EXISTS : C:\Ssc\TOKENLIMIT
TYPE TEXT : Penukaran Token untuk item yang dipilih sudah pernah
ENDIF
IF FILE EXISTS : C:\Ssc\TOKENMIN
TYPE TEXT : Token tidak mencukupi
ENDIF
Keyboard : Enter : KeyPress
ENDIF
IF FILE EXISTS : C:\Ssc\PASTEPANGKAT
DELETE FILE : C:\Ssc\PASTEPANGKAT
Keyboard : Right : KeyPress
IF FILE EXISTS : C:\*RANK*
Keyboard : Right : KeyPress
Keyboard : Right : KeyPress
Keyboard : Right : KeyPress
Keyboard : Right : KeyPress
Keyboard : Right : KeyPress
Keyboard : Right : KeyPress
ENDIF
DELAY : 50
Keyboard : Apps : KeyPress
DELAY : 100
Keyboard : S : KeyPress
DELAY : 1000
Keyboard : Enter : KeyPress
DELAY : 200
IF FILE EXISTS : C:\*RANK*
Keyboard : F2 : KeyPress
Keyboard : Back : KeyPress
Keyboard : Back : KeyPress
Keyboard : Back : KeyPress
Keyboard : Back : KeyPress
Keyboard : Left : KeyPress
Keyboard : Left : KeyPress
Keyboard : ShiftLeft : KeyDown
Keyboard : Home : KeyPress
Keyboard : ShiftLeft : KeyUp
Keyboard : Delete : KeyPress
IF CLIPBOARD EQUALS : k_0.png : 0 : 1
Keyboard : Delete : KeyPress
ENDIF
IF CLIPBOARD EQUALS : k_1.png : 0 : 1
Keyboard : Delete : KeyPress
ENDIF
IF CLIPBOARD EQUALS : k_2.png : 0 : 1
Keyboard : Delete : KeyPress
ENDIF
IF CLIPBOARD EQUALS : k_3.png : 0 : 1
Keyboard : Delete : KeyPress
ENDIF
IF CLIPBOARD EQUALS : k_4.png : 0 : 1
Keyboard : Delete : KeyPress
ENDIF
IF CLIPBOARD EQUALS : k_5.png : 0 : 1
Keyboard : Delete : KeyPress
ENDIF
IF CLIPBOARD EQUALS : k_6.png : 0 : 1
Keyboard : Delete : KeyPress
ENDIF
IF CLIPBOARD EQUALS : k_7.png : 0 : 1
Keyboard : Delete : KeyPress
ENDIF
IF CLIPBOARD EQUALS : k_8.png : 0 : 1
Keyboard : Delete : KeyPress
ENDIF
IF CLIPBOARD EQUALS : k_9.png : 0 : 1
Keyboard : Delete : KeyPress
ENDIF
ENDIF
Mouse : 0 : 0 : Click : 0 : 1 : 0
DELAY : 150
Mouse : 1375 : 978 : Wheel : 0 : 0 : 0
DELAY : 50
COPY FILE : C:\Ssc\X : C:\Ssc\SUKSES
GOTO : CheckShop
ENDIF
IF FILE EXISTS : C:\Ssc\PASTELEVEL*
Keyboard : Right : KeyPress
Keyboard : Right : KeyPress
Keyboard : Right : KeyPress
Keyboard : Back : KeyPress
DELAY : 100
ENDIF
DELAY : 150
IF FILE EXISTS : C:\Ssc\PASTECASH
Keyboard : Right : KeyPress
Keyboard : Right : KeyPress
Keyboard : Right : KeyPress
Keyboard : Right : KeyPress
Keyboard : Right : KeyPress
Keyboard : Right : KeyPress
Keyboard : Back : KeyPress
DELAY : 100
TYPE TEXT : Cash= 
ENDIF
DELAY : 150
IF FILE EXISTS : C:\Ssc\COPY*
Keyboard : F2 : KeyPress
DELAY : 50
Keyboard : ShiftLeft : KeyDown
DELAY : 50
Keyboard : Home : KeyPress
Keyboard : ShiftLeft : KeyUp
DELAY : 50
Keyboard : ControlLeft : KeyDown
DELAY : 50
Keyboard : C : KeyPress
Keyboard : ControlLeft : KeyUp
ELSE
IF FILE EXISTS : C:\Ssc\PASTE*
PASTE
IF FILE EXISTS : C:\Ssc\PASTELEVEL*
Keyboard : Back : KeyPress
Keyboard : F2 : KeyPress
Keyboard : Home : KeyPress
Keyboard : Back : KeyPress
TYPE TEXT : LEVEL = 
Keyboard : End : KeyPress
Keyboard : Space : KeyPress
ENDIF
IF FILE EXISTS : C:\Ssc\FREE
Keyboard : Back : KeyPress
DELETE FILE : C:\Ssc\FREE
TYPE TEXT : _FREE_
ENDIF
IF FILE EXISTS : C:\Ssc\PREMIUM
Keyboard : Back : KeyPress
DELETE FILE : C:\Ssc\PREMIUM
TYPE TEXT : _PREMIUM_
ENDIF
DELAY : 50
IF CLIPBOARD EQUALS : {#crlf#} : 0 : 1
Keyboard : Back : KeyPress
ENDIF
IF CLIPBOARD EQUALS : Center : 0 : 1
GOTO : ClearTUC
ENDIF
IF CLIPBOARD EQUALS : , : 0 : 1
LABEL : ClearTUC
Keyboard : F2 : KeyPress
REPEAT : 3 : 0 : 0 :  : 0 : 0
IF FILE EXISTS : C:\Ssc\PASTECASH
Keyboard : ShiftLeft : KeyDown
Keyboard : ControlLeft : KeyDown
Keyboard : Left : KeyPress
Keyboard : Left : KeyPress
Keyboard : ControlLeft : KeyUp
Keyboard : ShiftLeft : KeyUp
DELAY : 50
Keyboard : Back : KeyPress
Keyboard : Back : KeyPress
EXIT LOOP
ENDIF
Keyboard : Left : KeyPress
Keyboard : Left : KeyPress
Keyboard : Left : KeyPress
Keyboard : Back : KeyPress
ENDREPEAT
ENDIF
ENDIF
ENDIF
DELAY : 100
Mouse : 0 : 0 : Click : 0 : 1 : 0
DELAY : 150
Mouse : 1375 : 978 : Wheel : 0 : 0 : 0
DELAY : 50
Keyboard : ControlLeft : KeyDown
DELAY : 50
Keyboard : S : KeyPress
Keyboard : ControlLeft : KeyUp
DELAY : 100
IF FILE EXISTS : C:\Ssc\COPYID
DELETE FILE : C:\Ssc\COPYID
GOTO : ChromeOpen
ENDIF
IF FILE EXISTS : C:\Ssc\TOKEN*
DELETE FILE : C:\Ssc\TOKENBUY
DELETE FILE : C:\Ssc\TOKENMIN
DELETE FILE : C:\Ssc\TOKENLIMIT
GOTO : CheckLevel
ENDIF
IF FILE EXISTS : C:\Ssc\COPYPW
DELETE FILE : C:\Ssc\COPYPW
GOTO : Copy_PW
ENDIF
IF FILE EXISTS : C:\Ssc\COPYPW1
DELETE FILE : C:\Ssc\COPYPW1
GOTO : Re-Check
ENDIF
IF FILE EXISTS : C:\Ssc\COPYPW2
GOTO : ChangePw
ENDIF
IF FILE EXISTS : C:\Ssc\COPYLINK
GOTO : CheckShop
ENDIF
IF FILE EXISTS : C:\Ssc\COPYVOUCHER
GOTO : CheckTopup
ENDIF
CLEAR CLIPBOARD
DELAY : 50
IF FILE EXISTS : C:\Ssc\PASTENICK
DELETE FILE : C:\Ssc\PASTENICK
COPY FILE : C:\Ssc\X : C:\Ssc\SUKSES
GOTO : CheckExp
ENDIF
IF FILE EXISTS : C:\Ssc\PASTEEXP
DELETE FILE : C:\Ssc\PASTEEXP
COPY FILE : C:\Ssc\X : C:\Ssc\SUKSES
GOTO : CheckPangkat
ENDIF
IF FILE EXISTS : C:\Ssc\PASTELEVEL
DELETE FILE : C:\Ssc\PASTELEVEL
COPY FILE : C:\Ssc\X : C:\Ssc\SUKSES
GOTO : CheckTopup
ENDIF
IF FILE EXISTS : C:\Ssc\*TOPUP
Keyboard : Right : KeyPress
Keyboard : Right : KeyPress
Keyboard : Right : KeyPress
Keyboard : Right : KeyPress
Keyboard : Right : KeyPress
Keyboard : F2 : KeyPress
Keyboard : Space : KeyPress
IF FILE EXISTS : C:\Ssc\GAGALTOPUP
DELETE FILE : C:\Ssc\GAGALTOPUP
TYPE TEXT : = GAGAL
Keyboard : Enter : KeyPress
GOTO : CheckCash
ENDIF
IF FILE EXISTS : C:\Ssc\BERHASILTOPUP
DELETE FILE : C:\Ssc\BERHASILTOPUP
TYPE TEXT : = SUKSES
Keyboard : Enter : KeyPress
GOTO : CheckCash
ENDIF
BREAKPOINT
ENDIF
IF FILE EXISTS : C:\Ssc\KOSONG
DELETE FILE : C:\Ssc\KOSONG
SET CLIPBOARD : Voucher Tidak Terisi : 0 :  
GOTO : PASTE
ENDIF
IF FILE EXISTS : C:\Ssc\PASTECASH
DELETE FILE : C:\Ssc\PASTECASH
COPY FILE : C:\Ssc\X : C:\Ssc\SUKSES
GOTO : CheckPassword
ENDIF
IF FILE EXISTS : C:\Ssc\NONICK
SET CLIPBOARD : Belum ada Nick : 0 : 
GOTO : PASTE
ENDIF
IF FILE EXISTS : C:\Ssc\POLOS
SET CLIPBOARD : Poloss : 0 : 
SET CLIPBOARD : POLOS : 0 : 
GOTO : PASTE
ENDIF
IF FILE EXISTS : C:\Ssc\VERIF
SET CLIPBOARD : VERIF  |  Bisa masuk ke channel Premium : 0 : 
GOTO : PASTE
ENDIF
IF FILE EXISTS : C:\Ssc\SUKSES
CLEAR CLIPBOARD
DELAY : 50
GOTO : PASTE
ENDIF
IF FILE EXISTS : C:\Ssc\NON
SET CLIPBOARD : KENONAKTIF : 0 : 
GOTO : PASTE
ENDIF
IF FILE EXISTS : C:\Ssc\GAGALLOGIN
SET CLIPBOARD : Melampaui jumlah kegagalan login : 0 : 
GOTO : PASTE
ENDIF
IF FILE EXISTS : C:\Ssc\ERROR
IF FILE EXISTS : C:\Ssc\PWNEW
DELETE FILE : C:\Ssc\PWNEW
CLEAR CLIPBOARD
DELAY : 50
GOTO : PASTE
ENDIF
SET CLIPBOARD : ID atau PW tidak sesuai atau ERROR : 0 : 
GOTO : PASTE
ENDIF
ENDIF
SET CLIPBOARD : STOP : 0 : 
GOTO : PageLogout
LABEL : PASTE
Keyboard : Delete : KeyPress
DELAY : 200
Keyboard : F2 : KeyPress
DELAY : 200
IF CLIPBOARD EQUALS :  : 0 : 3
TYPE DATE : dd MMMM yyyy  |  HH:mm:ss
ELSE
PASTE
ENDIF
Keyboard : Enter : KeyDown
Keyboard : Enter : KeyUp
Keyboard : Down : KeyDown
Keyboard : Down : KeyUp
REPEAT : 6 : 0 : 0 : 0 : 0 : 0
Keyboard : Enter : KeyDown
Keyboard : Enter : KeyUp
Keyboard : Down : KeyDown
Keyboard : Down : KeyUp
ENDREPEAT
DELAY : 150
Keyboard : ControlLeft : KeyDown
DELAY : 50
Keyboard : S : KeyPress
Keyboard : ControlLeft : KeyUp
WAIT FOR CURSOR
LABEL : CLEAR
CLEAR CLIPBOARD
DELAY : 50
IF FILE EXISTS : C:\Ssc\X
ELSE
MESSAGE BOX : File X tidak ditemukan.... {#crlf#}{#crlf#}Pastikan file X sudah tersedia dan dimasukkan pada lokasi folder C:\Ssc\
BREAKPOINT
ENDIF
IF FILE EXISTS : C:\Ssc\StopPB.bat
ELSE
MESSAGE BOX : File StopPB.bat tidak ditemukan.... {#crlf#}{#crlf#}Pastikan file StopPB.bat sudah tersedia dan dimasukkan pada lokasi folder C:\Ssc\
BREAKPOINT
ENDIF
DELETE FILE : C:\Ssc\1
DELETE FILE : C:\Ssc\2
DELETE FILE : C:\Ssc\3
DELETE FILE : C:\Ssc\4
DELETE FILE : C:\Ssc\5
DELETE FILE : C:\Ssc\6
DELETE FILE : C:\Ssc\7
DELETE FILE : C:\Ssc\8
DELETE FILE : C:\Ssc\COPYID
DELETE FILE : C:\Ssc\COPYLINK
DELETE FILE : C:\Ssc\COPYPW
DELETE FILE : C:\Ssc\COPYPW1
DELETE FILE : C:\Ssc\COPYPW2
DELETE FILE : C:\Ssc\COPYVOUCHER
DELETE FILE : C:\Ssc\ERROR
DELETE FILE : C:\Ssc\NON
DELETE FILE : C:\Ssc\NONICK
DELETE FILE : C:\Ssc\PASTENICK
DELETE FILE : C:\Ssc\PASTEEXP
DELETE FILE : C:\Ssc\PASTEPANGKAT
DELETE FILE : C:\Ssc\PASTELEVEL
DELETE FILE : C:\Ssc\FREE
DELETE FILE : C:\Ssc\PREMIUM
DELETE FILE : C:\Ssc\PASTECASH
DELETE FILE : C:\Ssc\POLOS
DELETE FILE : C:\Ssc\PWNEW
DELETE FILE : C:\Ssc\SUKSES
DELETE FILE : C:\Ssc\TOKENBUY
DELETE FILE : C:\Ssc\TOKENMIN
DELETE FILE : C:\Ssc\TOKENLIMIT
DELETE FILE : C:\Ssc\VERIF
DELETE FILE : C:\Ssc\GAGALTOPUP
DELETE FILE : C:\Ssc\GAGALLOGIN
DELETE FILE : C:\Ssc\KOSONG
DELETE FILE : C:\Ssc\STOP
DELAY : 500
COMMENT : =ChromeClose=d186b0aef93e78474ce5cc0da36287de
LABEL : PageLogout
IF FILE EXISTS : C:\Ssc\LOGIN
DELETE FILE : C:\Ssc\LOGIN
OPEN FILE : Chrome.exe : https://www.pointblank.id/logout : 0
DELAY : 3000
ENDIF
LABEL : ChromeClose
CLOSE WINDOW : Chrome : 0
IF PROCESS EXISTS : Chrome
OPEN FILE : C:\Ssc\StopPB.bat :  : 1
ENDIF
IF CLIPBOARD EQUALS : STOP : 0 : 0
IF FILE EXISTS : C:\Ssc\STOP
DELETE FILE : C:\Ssc\STOP
MESSAGE BOX : ======= S E L E S A I ======={#crlf#}{#crlf#}Semua ID telah dikerjakan, TERIMAKASIH...!
BREAKPOINT
ELSE
COPY FILE : C:\Ssc\X : C:\Ssc\STOP
ENDIF
ENDIF
DELAY : 2000
GOTO : ___START
