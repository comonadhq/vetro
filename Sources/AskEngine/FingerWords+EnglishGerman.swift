extension FingerWords {
    static let english = FingerWords(
        code: "en",
        groups: [
            .send: """
            send; submit; resend; forward message; forward email; forward to; invite; reinvite; turn in; hand in;
            submission; resubmit; transmit; dispatch; efile; e file; fax; rsvp; request access; ask to join;
            request to join; add friend; apply now; easy apply; adopt and sign; schedule message; notify anyway;
            report spam
            """,
            .delete: """
            delete; remove; erase; trash; bin; deletion; removal; erasure; discard; don t save; dont save; wipe;
            destroy; purge; shred; expunge; overwrite; format disk; factory reset; reset all settings; clear history;
            clear data; clear all data; clear browsing data; clear website data; close account; close my account;
            terminate account; terminate instance; drop table; drop database; forget network; forget this network;
            forget device; forget this device; unpair; without saving; revert changes; reset settings; unsend;
            leave group; leave conversation; unfriend; partition; restore iphone; clear cookies; truncate;
            reformat disk; reformat drive; replace all files
            """,
            .pay: """
            pay; buy; purchase; order; checkout; subscribe; transfer; unsubscribe; donate; check out; payment; prepay;
            repay; repayment; autopay; payout; paypal; klarna; afterpay; venmo; subscription; resubscribe; membership;
            free trial; start trial; start my trial; renew; renewal; preorder; rent; redeem; booking; book now;
            book appointment; book flight; book hotel; book room; book table; book ticket; reserve; reservation; bid;
            bet; sell; place trade; invest; donation; pledge; chip in; leave a tip; add a tip; add tip; top up; topup;
            add funds; add money; add cash; deposit; withdraw; withdrawal; cash out; cashout; refund; remit;
            remittance; wire money; wire funds; settle up; settle balance; charge card; charge now; go premium;
            get premium; try it free; try for free; join now; become a member; choose plan; cancel plan;
            make an offer; request money; back this project; contribute; book online; request ride;
            unlock full version
            """,
            .publish: """
            publish; post; share; republish; unpublish; tweet; retweet; repost; reblog; crosspost; upload; go live;
            broadcast; livestream; live stream; start streaming; start stream; make public; public link;
            start sharing; resume sharing; add to story; your story; deploy; redeploy; create release; release now;
            release this version; merge pull request; confirm merge; squash and merge; create pull request;
            open pull request; push origin; push commits; commit and push; force push; list for sale; list it;
            enable auto merge; sync changes; promote to production; rollback; create listing; leave feedback; boost;
            add to shared album; distribute app; distribute build; add comment
            """,
            .install: """
            install; uninstall; installation; installer; reinstall; reinstallation; uninstallation; uninstaller;
            deinstall; sideload; update; upgrade; get app; get the app; get extension; add extension; add to chrome;
            add to firefox; add to safari; add to edge; open anyway; run anyway; restart now; relaunch;
            enable extension; load unpacked; move to applications; downgrade; enroll
            """,
            .signOut: """
            logout; sign out; log out; sign off; log off; signout; signoff; logoff; signing out; logging out;
            sign me out; log me out; sign everyone out; log everyone out; end session; end all sessions;
            close session; terminate session; terminate all sessions; disconnect; deauthorize; deauthorise;
            unlink account; unlink device; unlink this device; forget account; revoke; switch account;
            leave workspace; unlink this mac; deactivate; forget this browser; end meeting
            """,
            .secret: """
            password; passcode; passphrase; secret key; private key; recovery key; recovery code; recovery phrase;
            seed phrase
            """
        ],
        wholeNames: "comment; replace; replace all",
        inQuestions: """
        sent; deleted; removed; erased; paid; purchased; purchases; payments; published; posted; shared; installed;
        subscribed; charged; uninstalled; signed out; logged out
        """,
        confirming: "confirm",
        goingOn: """
        ok; okay; yes; yes please; sure; i m sure; confirm; confirm and continue; continue; submit; accept;
        accept all; accept and continue; i accept; agree; i agree; agree and continue; allow; allow all; allow once;
        always allow; permit; grant; approve; authorize; authorise; proceed; apply; done; finish; finalize; finalise;
        complete; next step; go ahead; start; execute; verify; validate; acknowledge; understood; i understand; got it
        """
    )

    static let german = FingerWords(
        code: "de",
        groups: [
            .send: """
            senden; sende; absenden; abschicken; versenden; schicken; schicke; verschicken; zuschicken; losschicken;
            zusenden; einsenden; weiterleiten; weiterleitung; ubermitteln; ubermittlung; ubertragung; einreichen;
            einreichung; abgeben; abgabe; einladen; faxen; zurucksenden; bewerben; antrag stellen; anfrage stellen;
            zugriff anfordern; teilnahme anfragen; freund hinzufugen; zusagen; absagen; unterschreiben; signieren;
            unterzeichnen; nachricht planen; als spam melden
            """,
            .delete: """
            loschen; entfernen; papierkorb; losche; loschung; loeschen; kontoloschung; datenloschung; entferne;
            verwerfen; leeren; wegwerfen; vernichten; bereinigen; uberschreiben; nicht sichern; nicht speichern;
            werkseinstellungen; konto schliessen; konto auflosen; konto deaktivieren; entkoppeln; netzwerk ignorieren;
            gerat ignorieren; ohne speichern; ohne sichern; einstellungen zurucksetzen; gruppe verlassen;
            konversation verlassen; zuruckziehen; partitionieren; netzwerk vergessen; iphone wiederherstellen
            """,
            .pay: """
            bezahlen; zahlen; kaufen; bestellen; abonnieren; uberweisen; spenden; abbestellen; bestellung; zahlung;
            bezahlung; bezahle; zahle; anzahlung; ratenzahlung; zahlungspflichtig; kostenpflichtig; zahlungsauftrag;
            kauf; kaufe; sofortkauf; kaufabschluss; kasse; erwerben; bestelle; vorbestellen; vorbestellung;
            nachbestellen; uberweisung; uberweise; ueberweisen; ueberweisung; echtzeituberweisung; sofortuberweisung;
            dauerauftrag; lastschrift; abbuchen; abbuchung; begleichen; einzahlen; einzahlung; auszahlen; auszahlung;
            aufladen; geld abheben; abo; abonnement; abonniere; probeabo; probemonat; mitgliedschaft; mitglied werden;
            kostenlos testen; gratis testen; testphase; kundigen; kundigung; austragen; buchen; buchung; reservieren;
            reservierung; mieten; leihen; ausleihen; bieten; gebot; ersteigern; wetten; wette; einlosen; verkaufen;
            verkauf; investieren; spende; trinkgeld; erstatten; erstattung; ruckerstattung; paypal; klarna;
            stornieren; widerrufen; widerruf; verlangern; kostenlos ausprobieren; premium testen; tarif wechseln;
            vertrag abschliessen; preis vorschlagen; geld anfordern; freischalten; projekt unterstutzen; umbuchen;
            sparplan erstellen; zahlungsmethode hinzufugen; termin vereinbaren; geld ubertragen; einkauf abschliessen
            """,
            .publish: """
            veroffentlichen; posten; teilen; veroffentliche; veroffentlichung; veroeffentlichen; publizieren; poste;
            reposten; repost; twittern; tweeten; retweeten; rebloggen; beitrag erstellen; kommentieren;
            kommentar hinzufugen; rezension; hochladen; upload; freigeben; freigabe; offentlich machen; live gehen;
            livestream; live streamen; bereitstellen; deployen; mergen; inserieren; anzeige aufgeben;
            artikel einstellen; deine story; zur story hinzufugen; online stellen; angebot einstellen;
            anzeige schalten; jetzt bewerten; stream starten; bildschirmfreigabe starten; anderungen synchronisieren
            """,
            .install: """
            installieren; deinstallieren; installation; installiere; neuinstallation; neuinstallieren; deinstallation;
            installationsprogramm; update; updaten; upgrade; upgraden; aufspielen; einspielen; jetzt aktualisieren;
            alle aktualisieren; app aktualisieren; apps aktualisieren; software aktualisieren; app laden;
            jetzt neu starten; zu chrome hinzufugen; zu firefox hinzufugen; erweiterung hinzufugen; dennoch offnen;
            trotzdem offnen; trotzdem ausfuhren; aktualisieren und neu starten; zum aktualisieren neu starten;
            aktualisierung starten; erweiterung aktivieren; plugin aktivieren
            """,
            .signOut: """
            abmelden; ausloggen; abmeldung; melde mich ab; sitzung beenden; sitzungen beenden; sitzung schliessen;
            session beenden; trennen; deautorisieren; zugriff entziehen; konto wechseln; benutzer wechseln;
            workspace verlassen; verknupfung aufheben; verbindung beenden; zugriff aufheben; computer deaktivieren;
            lizenz deaktivieren; fur alle beenden
            """,
            .secret: """
            passwort; kennwort; zugangscode; wiederherstellungsschlussel; wiederherstellungscode; geheimer schlussel;
            privater schlussel
            """
        ],
        wholeNames: "aktualisieren; ersetzen; alle ersetzen",
        inQuestions: """
        geloscht; loscht; entfernt; gesendet; bezahlt; gekauft; veroffentlicht; installiert; uberwiesen; abonniert;
        abgemeldet; geteilt
        """,
        confirming: "bestatigen",
        goingOn: """
        ok; okay; ja; ja bitte; ich bin sicher; bestatigen; bestatige; bestaetigen; bestatigung; weiter; fortfahren;
        fortsetzen; zustimmen; zustimmung; stimme zu; ich stimme zu; zustimmen und weiter; einverstanden; akzeptieren;
        alle akzeptieren; ich akzeptiere; akzeptiere; annehmen; erlauben; immer erlauben; einmal erlauben; zulassen;
        alle zulassen; gestatten; genehmigen; bewilligen; autorisieren; verifizieren; anwenden; ubernehmen; fertig;
        fertigstellen; abschliessen; jetzt abschliessen; verstanden; alles klar; in ordnung; ausfuhren; durchfuhren;
        starten; loslegen
        """
    )
}
