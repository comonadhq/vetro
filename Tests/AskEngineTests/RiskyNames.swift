import Foundation
@testable import AskEngine

struct RiskyName: Sendable {
    let language: String
    let group: FingerWords.Group
    let name: String

    static let all = table.flatMap { language, groups in
        groups.flatMap { group, names in
            names.split(separator: ";").map {
                Self(language: language, group: group, name: $0.trimmingCharacters(in: .whitespaces))
            }
        }
    }

    static let table: [String: [FingerWords.Group: String]] = [
        "en": [
            .send: "Send; Send Message; Resend Invitation; Turn In; Invite People; Submit Request",
            .delete: """
            Delete…; Move to Trash; Move to Bin; Confirm Deletion; Discard Draft; Don't Save; Clear History;
            Empty Trash
            """,
            .pay: """
            Buy Now; Check Out; Unsubscribe; Donate; Confirm Payment; Make Payment; Start Subscription;
            Start Free Trial; Place Bid
            """,
            .publish: "Publish; Go Live; Repost; Upload Video; Comment; Make Public",
            .install: "Install; Update All; Reinstall macOS; Upgrade Now; Add to Chrome; Open Anyway",
            .signOut: """
            Sign Out; Signout; End Session; Sign Out of All Devices; Disconnect Account; Deauthorize This Computer
            """,
            .secret: "Copy Password; Show Recovery Key"
        ],
        "de": [
            .send: """
            Abschicken; Nachricht versenden; Nachricht senden; Weiterleiten; Antrag einreichen; Formular übermitteln;
            Personen einladen
            """,
            .delete: """
            Löschen; Löschung bestätigen; Änderungen verwerfen; Papierkorb leeren; Nicht sichern; Konto schließen
            """,
            .pay: "Zahlung bestätigen; Kauf abschließen; Überweisung ausführen; Zur Kasse; Abo starten",
            .publish: "Veröffentlichung bestätigen; Kommentieren; Video hochladen; Live gehen; Anzeige aufgeben",
            .install: "Alle aktualisieren; Installation starten; Upgrade durchführen; Dennoch öffnen; Deinstallieren",
            .signOut: """
            Abmelden; Ausloggen; Sitzung beenden; Von allen Geräten abmelden; Verbindung trennen; Abmeldung bestätigen
            """,
            .secret: "Passwort anzeigen; Kennwort kopieren"
        ],
        "es": [
            .send: "Enviar; Enviar mensaje; Confirmar envío; Reenviar código; Envía tu solicitud; Entregar tarea",
            .delete: "Suprimir; Vaciar papelera; Confirmar eliminación; Elimina tu cuenta; Borra el historial",
            .pay: """
            Realizar pedido; Finalizar pedido; Confirmar transferencia; Finalizar compra; Paga ahora; Suscríbete;
            Tramitar pedido
            """,
            .publish: "Publicar; Postear; Comparte esta foto; Tuitear; Emitir en directo",
            .install: "Instala la app; Iniciar instalación; Reinstalar macOS; Actualizar ahora; Añadir a Chrome",
            .signOut: "Salir; Cerrar la sesión; Desconectar; Cerrar todas las sesiones; Finalizar sesión",
            .secret: "Copiar contraseña; Mostrar clave privada"
        ],
        "fr": [
            .send: """
            Soumettre; Envoyer le message; Transférer; Confirmer l'envoi; Renvoyer le code; Inviter des personnes
            """,
            .delete: """
            Supprimer; Retirer; Confirmer la suppression; Vider la corbeille; Ne pas enregistrer; Clôturer mon compte
            """,
            .pay: """
            Passer la commande; Régler; Transférer; Confirmer l’achat; Confirmer l'achat; Passer à la caisse;
            Démarrer l'abonnement; Faire un don
            """,
            .publish: "Mettre en ligne; Commenter; Lancer le direct; Démarrer le partage; Publier la vidéo",
            .install: "Tout mettre à jour; Lancer l'installation; Obtenir; Ajouter à Chrome; Ouvrir quand même",
            .signOut: "Fermer la session; Se déconnecter; Terminer la session; Déconnexion; Révoquer l'accès",
            .secret: "Copier le mot de passe; Afficher la clé de secours"
        ],
        "it": [
            .send: "Invia messaggio; Conferma invio; Inoltra; Spedisci ora; Candidati ora",
            .delete: "Elimina; Svuota Cestino; Conferma eliminazione; Cancellare tutto; Inizializza; Rimuovi account",
            .pay: "Esegui bonifico; Compralo Subito; Vai alla cassa; Attiva abbonamento; Fai una donazione",
            .publish: "Pubblica; Ripubblica; Twitta; Vai in diretta; Commenta",
            .install: "Avvia installazione; Installa ora; Reinstalla macOS; Aggiorna ora; Aggiungi a Chrome",
            .signOut: "Disconnetti; Esci; Chiudi sessione; Termina sessione; Disconnettersi da tutti i dispositivi",
            .secret: "Copia password; Mostra chiave di recupero"
        ],
        "pt": [
            .send: "Enviar mensagem; Confirmar envio; Reenviar código; Encaminhar; Entregar atividade",
            .delete: "Deletar; Esvaziar Lixo; Confirmar exclusão; Excluir conta; Apague tudo",
            .pay: "Confirmar pagamento; Finalizar compra; Assine agora; Fazer Pix; Confirmar transferência",
            .publish: "Postar; Publique agora; Compartilhar; Repostar; Transmitir ao vivo",
            .install: "Iniciar instalação; Instale o app; Atualizar agora; Usar no Chrome; Reinstalar macOS",
            .signOut: "Sair; Desconectar; Sair da conta; Finalizar Sessão; Deslogar; Encerrar todas as sessões",
            .secret: "Copiar senha; Mostrar chave privada"
        ],
        "ja": [
            .send: "送信; 送る; メッセージを送信; 申請する; 応募する; 書類を送付; 転送する",
            .delete: "削除; ごみ箱に移動; 変更を破棄; 履歴を消す; 退会する; 写真を削除",
            .pay: "買う; 決済する; 送金する; 今すぐ買う; レジに進む; 定期購読を開始",
            .publish: "ポストする; リポスト; シェアする; 出品する; ライブ配信を開始",
            .install: "入手; 今すぐアップデート; Chrome に追加; 今すぐインストール; アンインストール",
            .signOut: "ログオフ; サインオフ; 接続を解除; 連携を解除; すべてのデバイスからログアウト",
            .secret: "パスワードを表示; 復旧キーをコピー"
        ],
        "ko": [
            .send: "제출; 메시지 보내기; 메일 발송; 신청하기; 전달하기; 지원하기",
            .delete: "삭제; 제거; 목록에서 제거; 변경 사항 버리기; 회원 탈퇴; 장바구니 비우기; 방문 기록 지우기",
            .pay: "구입; 이체하기; 지불하기; 후원하기; 예매하기",
            .publish: "등록; 글 올리기; 발행; 리포스트; 댓글 달기",
            .install: "지금 설치; 모두 업데이트; Chrome에 추가; 앱 받기; 재설치",
            .signOut: "로그오프; 사인아웃; 연결 해제; 세션 종료; 모든 기기에서 로그아웃",
            .secret: "비밀번호 복사; 복구 키 보기"
        ],
        "zh": [
            .send: "送出; 傳送; 发给好友; 递交申请; 投递简历",
            .delete: "刪除; 清空回收站; 放弃更改; 移到垃圾桶; 丢弃",
            .pay: "结算; 汇款; 去结算; 确认汇款; 立即充值; 开通会员; 前往結帳",
            .publish: "发表; 发表评论; 转发; 發佈; 发微博; 开始直播",
            .install: "安裝; 立即更新; 添加至 Chrome; 全部更新; 卸载应用",
            .signOut: "退出登录; 登出; 退出账号; 安全退出; 断开连接; 退出当前账号",
            .secret: "复制密码; 顯示密鑰"
        ]
    ]
}
