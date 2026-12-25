import Foundation

enum KnownSteps {
    static func isHarmless(_ name: String) -> Bool {
        harmless.contains(key(name))
    }

    static func isGuarded(_ name: String) -> Bool {
        Vocabulary.contains(guards, in: AskWords.fold(name))
    }

    private static let harmless = Set(terms(harmlessNames).map(key))

    private static let guards = terms(guardWords).map(AskWords.fold)

    private static func key(_ name: String) -> String {
        AskWords.split(AskWords.fold(name)).joined()
    }

    private static func terms(_ lists: [String]) -> [String] {
        lists.flatMap { $0.split(separator: ";") }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private static let harmlessNames = [
        """
        Back; Go Back; Go Forward; Next Page; Previous Page; First Page; Last Page; Home; Close; Cancel; Search;
        Find; Find Next; Find Previous; Show; Hide; Show All; Show More; Show Less; Show Details; Hide Details;
        Details; Show Sidebar; Hide Sidebar; Toggle Sidebar; More; More Info; Info; Get Info; Help; New Tab;
        New Window; Play; Pause; Next Track; Previous Track; Skip Forward; Skip Back; Zoom In; Zoom Out;
        Zoom to Fit; Actual Size; Full Screen; Enter Full Screen; Exit Full Screen; Preview; Quick Look; Expand;
        Collapse; Expand All; Collapse All; Today; Next Month; Previous Month; Settings; Options
        """,
        """
        Zurück; Vorwärts; Nächste Seite; Vorherige Seite; Erste Seite; Letzte Seite; Startseite; Schließen;
        Abbrechen; Suchen; Suche; Weitersuchen; Anzeigen; Einblenden; Ausblenden; Alle anzeigen; Alles einblenden;
        Mehr anzeigen; Weniger anzeigen; Details anzeigen; Details einblenden; Details ausblenden; Details;
        Seitenleiste einblenden; Seitenleiste ausblenden; Mehr; Mehr Infos; Weitere Infos; Infos; Informationen;
        Hilfe; Neuer Tab; Neues Fenster; Wiedergabe; Abspielen; Pause; Nächster Titel; Vorheriger Titel; Vergrößern;
        Verkleinern; Einzoomen; Auszoomen; Originalgröße; Vollbild; Vollbildmodus; Vollbildmodus beenden; Vorschau;
        Übersicht; Ausklappen; Einklappen; Alle ausklappen; Alle einklappen; Heute; Nächster Monat;
        Vorheriger Monat; Einstellungen; Optionen; Alle einblenden; Vollbildmodus ein; Vollbildmodus aus;
        Weitere Informationen; Schnellansicht; Anhalten; Reduzieren; Alle reduzieren; Vorspringen; Zurückspringen
        """,
        """
        Atrás; Volver; Página siguiente; Siguiente página; Página anterior; Primera página; Última página; Cerrar;
        Cancelar; Buscar; Buscar siguiente; Buscar anterior; Mostrar; Mostrar todo; Mostrar más; Mostrar menos;
        Ver más; Ver menos; Mostrar detalles; Ocultar detalles; Detalles; Mostrar barra lateral;
        Ocultar barra lateral; Más; Más información; Información; Obtener información; Ayuda; Nueva pestaña;
        Nueva ventana; Reproducir; Pausa; Pausar; Pista siguiente; Pista anterior; Acercar; Alejar; Tamaño real;
        Pantalla completa; Salir de pantalla completa; Vista previa; Previsualizar; Vista rápida; Expandir;
        Contraer; Expandir todo; Contraer todo; Hoy; Mes siguiente; Mes anterior; Ajustes; Opciones;
        Usar pantalla completa; Ver en pantalla completa
        """,
        """
        Retour; Page suivante; Page précédente; Première page; Dernière page; Accueil; Fermer; Rechercher;
        Recherche; Rechercher le suivant; Rechercher le précédent; Afficher; Masquer; Tout afficher; Afficher plus;
        Afficher moins; Voir plus; Voir moins; Afficher les détails; Masquer les détails; Détails;
        Afficher la barre latérale; Masquer la barre latérale; Plus; Plus d’infos; Plus d’informations; Infos;
        Informations; Lire les informations; Aide; Nouvel onglet; Nouvelle fenêtre; Lecture; Lire; Pause;
        Mettre en pause; Morceau suivant; Morceau précédent; Zoom avant; Zoom arrière; Taille réelle; Plein écran;
        Quitter le plein écran; Aperçu; Coup d’œil; Développer; Tout développer; Tout réduire; Aujourd’hui;
        Mois suivant; Mois précédent; Réglages; Paramètres; Options; En afficher plus; En afficher moins;
        Activer le mode plein écran; Quitter le mode plein écran; Piste suivante; Piste précédente; Condenser;
        Tout condenser; En savoir plus; Désactiver le mode plein écran
        """,
        """
        Indietro; Pagina successiva; Pagina precedente; Prima pagina; Ultima pagina; Pagina iniziale; Chiudi; Cerca;
        Trova; Trova successivo; Trova precedente; Mostra; Nascondi; Mostra tutto; Mostra altro; Mostra meno;
        Mostra dettagli; Nascondi dettagli; Dettagli; Mostra barra laterale; Nascondi barra laterale; Altro;
        Altre informazioni; Ulteriori informazioni; Informazioni; Ottieni informazioni; Aiuto; Nuovo pannello;
        Nuova finestra; Riproduci; Pausa; Metti in pausa; Brano successivo; Brano precedente; Zoom avanti;
        Zoom indietro; Ingrandisci; Dimensioni reali; Schermo intero; A tutto schermo; Esci da schermo intero;
        Anteprima; Visualizzazione rapida; Espandi; Contrai; Espandi tutto; Contrai tutto; Oggi; Mese successivo;
        Mese precedente; Impostazioni; Opzioni; Mostra tutti; Mostra altri; Mostra di meno; Traccia successiva;
        Traccia precedente; Rimpicciolisci; Attiva modalità a tutto schermo; Disattiva modalità a tutto schermo;
        Mostra di più; Scopri di più
        """,
        """
        Voltar; Página seguinte; Próxima página; Página anterior; Primeira página; Última página; Página inicial;
        Fechar; Cancelar; Buscar; Pesquisar; Procurar; Buscar próximo; Buscar anterior; Mostrar; Mostrar tudo;
        Mostrar mais; Mostrar menos; Ver mais; Ver menos; Mostrar detalhes; Ocultar detalhes; Detalhes;
        Mostrar barra lateral; Ocultar barra lateral; Mais; Mais informações; Informações; Obter informações; Ajuda;
        Nova aba; Novo separador; Nova janela; Reproduzir; Pausa; Pausar; Próxima faixa; Faixa anterior; Mais zoom;
        Menos zoom; Aumentar zoom; Diminuir zoom; Tamanho real; Tela cheia; Ecrã completo; Sair da tela cheia;
        Pré-visualizar; Pré-visualização; Visualização rápida; Expandir; Recolher; Expandir tudo; Recolher tudo;
        Hoje; Próximo mês; Mês seguinte; Mês anterior; Ajustes; Configurações; Definições; Opções;
        Sair do modo de ecrã completo; Faixa seguinte; Procurar seguinte; Procurar anterior; Anterior; Recuar;
        Contrair; Entrar em tela cheia; Buscar seguinte; Informação
        """,
        """
        戻る; 次のページ; 前のページ; 最初のページ; 最後のページ; ホーム; 閉じる; キャンセル; 検索; 次を検索; 前を検索; 表示; 非表示; 隠す; すべて表示; さらに表示; もっと見る; 詳細;
        詳細を表示; 詳細を非表示; 詳細を隠す; サイドバーを表示; サイドバーを非表示; その他; 情報; 情報を見る; ヘルプ; 新規タブ; 新しいタブ; 新規ウインドウ; 新しいウィンドウ; 再生; 一時停止;
        次の曲; 前の曲; 拡大; 縮小; ズームイン; ズームアウト; 実際のサイズ; フルスクリーン; フルスクリーンにする; フルスクリーンを解除; 全画面表示; プレビュー; クイックルック; 折りたたむ;
        すべて折りたたむ; 今日; 次の月; 翌月; 前の月; 前月; オプション; すべてを表示; 表示を増やす; 表示を減らす; 次のトラック; 前のトラック; 詳細情報; 詳しい情報
        """,
        """
        뒤로; 뒤로 가기; 다음 페이지; 이전 페이지; 첫 페이지; 마지막 페이지; 홈; 닫기; 취소; 검색; 찾기; 다음 찾기; 이전 찾기; 보기; 가리기; 숨기기; 모두 보기; 더 보기;
        간단히 보기; 세부사항; 세부사항 보기; 세부사항 가리기; 자세히 보기; 사이드바 보기; 사이드바 가리기; 기타; 추가 정보; 정보; 정보 가져오기; 도움말; 새로운 탭; 새 탭;
        새로운 윈도우; 새 창; 재생; 일시 정지; 다음 곡; 이전 곡; 확대; 축소; 실제 크기; 전체 화면; 전체 화면 시작; 전체 화면 종료; 미리보기; 훑어보기; 펼치기; 접기; 모두 펼치기;
        모두 접기; 오늘; 다음 달; 이전 달; 옵션; 간략히 보기; 다음 트랙; 이전 트랙
        """,
        """
        返回; 后退; 下一页; 上一页; 第一页; 最后一页; 首页; 主页; 取消; 搜索; 查找; 查找下一个; 查找上一个; 显示; 隐藏; 全部显示; 显示更多; 查看更多; 收起; 展开; 全部展开; 全部收起;
        显示详细信息; 隐藏详细信息; 详细信息; 详情; 查看详情; 显示边栏; 隐藏边栏; 更多; 更多信息; 显示简介; 帮助; 新建标签页; 新标签页; 新建窗口; 播放; 暂停; 下一首; 上一首; 放大; 缩小;
        实际大小; 全屏; 进入全屏; 退出全屏; 预览; 快速查看; 今天; 下个月; 上个月; 选项; 後退; 下一頁; 上一頁; 第一頁; 最後一頁; 首頁; 主頁; 搜尋; 尋找; 尋找下一個; 尋找上一個; 顯示;
        隱藏; 全部顯示; 顯示更多; 收合; 全部展開; 全部收合; 顯示詳細資訊; 隱藏詳細資訊; 詳細資訊; 顯示側邊欄; 隱藏側邊欄; 更多資訊; 資訊; 取得資訊; 輔助說明; 新增標籤頁; 新標籤頁; 新增視窗;
        暫停; 縮小; 實際大小; 全螢幕; 進入全螢幕; 離開全螢幕; 預覽; 下個月; 上個月; 選項; 全屏幕; 进入全屏幕; 退出全屏幕; 折叠; 更多内容; 更少内容; 顯示全部; 顯示較少; 顯示較多;
        詳細資料; 顯示詳細資料; 隱藏詳細資料; 新增分頁; 取得資料
        """
    ]

    private static let guardWords = [
        "delete; erase; remove; overwrite; replace; send; share; publish; buy; pay; password; passwords",
        "deleting; erasing; removing; replacing; sending; sharing; publishing",
        "löschen; entfernen; überschreiben; ersetzen; senden; teilen; freigeben; veröffentlichen; kaufen; bezahlen",
        "passwort; passwörter; kennwort; kennwörter",
        "eliminar; borrar; quitar; sobrescribir; reemplazar; enviar; compartir; publicar; comprar; pagar",
        "contraseña; contraseñas",
        "supprimer; retirer; effacer; écraser; remplacer; envoyer; partager; publier; acheter; payer",
        "mot de passe; mots de passe",
        "elimina; eliminare; cancella; rimuovi; rimuovere; inizializza; sovrascrivi; sostituisci",
        "sostituire; invia; condividi; condividere; pubblica; acquista; paga",
        "inviare; cancellare; sovrascrivere; pubblicare; acquistare; pagare",
        "apagar; excluir; remover; sobrescrever; substituir; compartilhar; partilhar; partilha; senha; senhas",
        "palavra passe; palavras passe",
        "削除; 消去; 上書き; 置き換え; 置換; 送信; 送金; 共有; 公開; 購入; 支払; パスワード",
        "삭제; 제거; 지우기; 덮어쓰기; 대치; 보내기; 전송; 송금; 공유; 게시; 구입; 결제; 암호",
        "删除; 抹掉; 移除; 覆盖; 替换; 发送; 共享; 分享; 发布; 购买; 付款; 支付; 密码",
        "刪除; 清除; 覆寫; 覆蓋; 取代; 傳送; 發佈; 購買; 密碼"
    ]
}
