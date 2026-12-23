# Quitter les tableurs sans perdre ce qui marche

La plupart des entreprises de 20 à 50 personnes tournent sur des tableurs, et les tableurs ne sont pas le problème. Ils sont souples, gratuits et compris de tous. Le problème commence quand plusieurs personnes dépendent du même fichier pour des décisions qui touchent les clients et la trésorerie. Ce guide vous donne les sept signes qu'un fichier a atteint ce point, montre ce que chaque tableur courant devient dans un système de gestion, trace un chemin de migration qui garde les fichiers comme imports et commence par celui qui fait le plus mal, et dit franchement ce que l'entreprise y gagne et ce qu'elle y perd.

## Les sept signes

Un tableur a fait son travail quand l'entreprise a grandi au-delà de lui. Voici les signes, dans l'ordre où les dirigeants les remarquent d'habitude.

1. **Deux copies.** Quelqu'un a enregistré « stock_v3_final » et quelqu'un d'autre « stock_v3_final_JK ». Personne n'est sûr de celui que l'entrepôt a utilisé ce matin.
2. **Une formule cassée que personne n'ose toucher.** La colonne de marge renvoie à un onglet masqué construit par une personne qui a quitté l'entreprise. Elle produit toujours un chiffre. Personne ne sait s'il est juste.
3. **Le même chiffre tapé deux fois.** Le prix entre dans le fichier des devis, puis à nouveau dans la facture. Quand l'un change, l'autre suit parfois.
4. **Un fichier devenu une base de données.** Cinq mille lignes, douze onglets, une recherche vers un autre fichier, des codes couleur qui veulent dire quelque chose pour trois personnes. Il met une minute à s'ouvrir.
5. **Une question à laquelle vous ne pouvez pas répondre sans quelqu'un.** « Quels clients nous doivent depuis plus de trente jours ? » est un rapport que quelqu'un construit le jeudi après-midi, chaque jeudi.
6. **Une décision prise sur un chiffre périmé.** Le fichier de stock disait huit ; le rayon en avait deux. On a promis au client six pièces qui n'existaient pas.
7. **Une règle qui vit dans un commentaire.** « Ne pas confirmer au-dessus de 10 000 € sans demander à Pierre » est écrit dans la cellule A1. On la suit quand on y pense.

Trois de ces signes, et le fichier est devenu un passif. Les sept, et l'entreprise paie déjà pour un système ; elle le paie simplement en erreurs et en soirées.

## Ce que chaque fichier devient

Le côté rassurant, c'est que chaque tableur courant a son équivalent exact dans un système de gestion. Rien de ce que vous suivez aujourd'hui ne disparaît ; cela passe dans un endroit qui le tient mieux.

**La liste de prix.** Un fichier de produits avec une colonne de coût, une colonne de prix et quelques remises propres à certains clients en commentaire. Elle devient un catalogue de produits et de variantes avec des listes de prix et des règles de prix : une liste par marché ou par client, des règles par produit, par catégorie ou par quantité, avec des dates de validité. Un devis se tarifie lui-même à partir de la bonne liste, et le prix spécial d'un client est une règle plutôt qu'une chose dont un commercial doit se souvenir.

**L'inventaire.** Un fichier par entrepôt, mis à jour quand quelqu'un y pense. Il devient un registre des mouvements de stock : chaque entrée et chaque sortie est un enregistrement, les réservations pour les commandes confirmées sont automatiques, et le niveau de stock se lit au lieu de s'encoder. Les lots, les emplacements et les codes-barres viennent avec, de sorte qu'un inventaire peut se faire en scannant.

**Le carnet de commandes.** Le fichier qui dit qui a commandé quoi et si c'est parti. Il devient des devis et des commandes de vente avec un état que le système fait avancer pour vous : une commande confirmée crée sa livraison, la livraison met à jour la quantité livrée, la facture reprend ce qui a été livré. La colonne « expédié ? » du fichier devient un statut que vous lisez au lieu de l'écrire.

**La liste des débiteurs.** Le fichier que le comptable met à jour après avoir lu les extraits de compte. Il devient le grand livre clients : les factures, les paiements qui leur sont rapprochés depuis l'extrait bancaire, la balance âgée et les rappels aux niveaux que vous fixez. La question « qui nous doit le plus ? » devient un rapport qui existe déjà, ou une question que vous posez à l'assistant.

**Le planning des congés.** Le calendrier partagé aux cellules colorées. Il devient des types de congé, des droits, des demandes et des approbations, avec un responsable qui approuve et un solde qui décompte. Qui est absent la semaine prochaine est une liste, et les notes salariales d'un contrat ne sont visibles que par les personnes qui doivent les voir.

**Le suivi de projet.** Le fichier des tâches, des responsables et des dates. Il devient des projets avec des jalons, des tâches avec des dépendances et des heures encodées en regard, et, pour un bureau de services, des factures créées à partir des heures. Un jalon atteint peut livrer sa part de la commande.

Chacun de ces éléments existe dans SORlean aujourd'hui, et chacun est décrit en mots simples sur la [page des domaines métier](/docs/modules) (en anglais). Les pièces ont été construites pour s'emboîter : la liste de prix qu'utilise le devis est celle qu'utilise la boutique, et le stock que la commande réserve est celui que l'entrepôt compte.

## Un chemin de migration qui garde les fichiers

Les dirigeants craignent deux choses en quittant les tableurs : perdre des données dans le déménagement et perdre la souplesse sur laquelle ils comptent. Un bon chemin répond aux deux.

**Commencez par le fichier qui fait le plus mal.** Pas le plus gros ni le plus central ; celui qui produit les erreurs. Pour un distributeur, c'est en général l'inventaire ou le carnet de commandes. Pour un bureau de services, le suivi de projet ou la liste des débiteurs. Un fichier, un domaine du système, un mois.

**Traitez le fichier comme un import, pas comme une réécriture.** Le fichier contient déjà vos produits, vos clients et vos prix, en colonnes. Ces colonnes correspondent aux champs du système. Le premier travail de la mise en place est de les charger, de les vérifier et de vous les montrer dans les nouveaux écrans. Vous devez reconnaître vos propres données dès le premier jour.

**Faites tourner les deux pendant une courte période.** Pendant deux ou trois semaines, l'entrepôt tient le fichier et le système en parallèle. Les écarts sont trouvés et expliqués. Quand les deux concordent depuis quinze jours, le fichier est figé et conservé comme archive.

**Ajoutez le domaine suivant quand le premier est calme.** Les clients et les produits chargés pour le carnet de commandes sont les mêmes que ceux dont la facturation a besoin, si bien que le deuxième domaine démarre avec ses données déjà en place. C'est le principal avantage d'un système unique sur des applications séparées : chaque domaine ajouté rejoint ceux qui sont déjà là.

**Gardez les tableurs pour ce qu'ils font bien.** L'analyse, les simulations, une liste ponctuelle pour un salon. Exportez depuis le système, travaillez dans le tableur, jetez le tableur. Le fichier cesse d'être la référence et redevient un outil.

La démo montre à quoi ressemble la destination. Northwind est un distributeur avec un an d'historique : connectez-vous comme le magasinier ou comme le comptable depuis [les scénarios](/#try) et regardez le stock ou les créances tels qu'ils apparaissent une fois les fichiers disparus. Le [modèle « grossiste »](/app/setup?preset=wholesaler) de l'assistant de paramétrage crée une entreprise vide façonnée de la même manière, prête pour vos propres imports.

## Ce que l'entreprise gagne

**Une seule vérité.** Il y a un seul enregistrement de chaque produit, de chaque client, de chaque commande. Quand le prix change, il change une fois. Quand l'entrepôt expédie, la commande le sait. Les coups de fil du vendredi s'arrêtent parce que tout le monde lit le même fait.

**L'historique.** Chaque modification d'un enregistrement est consignée : qui a changé quel champ, de quelle valeur à quelle valeur, quand. Le tableur ne retient que ses cellules actuelles ; le système retient comment elles en sont arrivées là. Quand un client conteste un prix, vous pouvez voir qui l'a fixé et quand.

**Les permissions.** Un tableur est visible en entier par quiconque a le lien. Dans le système, un commercial voit ses propres commandes, un client voit ses propres factures et aucun prix de revient, et le responsable RH voit les contrats que personne d'autre ne peut voir. Ce n'est pas une colonne masquée ; la base de données refuse tout simplement de montrer la ligne.

**Des règles qui tiennent.** Le commentaire de la cellule A1 devient une règle que le système applique : une commande au-dessus de la limite de crédit du client est refusée avec un message qui dit quoi faire, quelle que soit la personne qui essaie et quel que soit l'écran qu'elle utilise. Un outil d'IA à qui l'on demande de la confirmer est refusé de la même manière.

**Des réponses sans constructeur de rapports.** Le rapport qui prenait le jeudi après-midi existe déjà, ou devient une question tapée dans l'assistant, qui répond depuis la comptabilité sous les droits de la personne qui la pose.

## Ce que l'entreprise perd

Soyez honnête là-dessus avec votre équipe, parce qu'elle le sentira avant de sentir les gains.

**La liberté d'arranger un chiffre.** Dans un tableur, on peut ajuster une quantité pour que le mois ait bonne allure. Dans le système, le stock ne bouge que par un mouvement, une facture comptabilisée ne se modifie plus, et un état ne change que par l'action prévue pour cela. C'est tout l'intérêt, et c'est aussi la perte d'une certaine commodité.

**Les changements de structure instantanés.** Ajouter une colonne à un tableur prend une seconde. Ajouter un champ à un enregistrement du système est rapide aussi, les champs personnalisés ne demandent aucun travail technique, mais un nouveau type d'enregistrement ou une nouvelle règle est un petit travail pour votre intégrateur. En échange, le champ est typé, contrôlé et visible depuis tous les écrans.

**Travailler hors ligne sur un portable.** Le tableur fonctionne partout. Le système est un service auquel vos collaborateurs se connectent. La caisse peut travailler hors ligne et se synchroniser plus tard ; le reste attend une connexion.

**Le sentiment de posséder son propre fichier.** La personne qui a construit le fichier de stock a construit quelque chose. Associez-la à la correspondance des colonnes ; ce qu'elle sait des colonnes, c'est la migration.

## Ce que ce guide ne couvre pas

SORlean ne fait pas la paie, si bien que le fichier des salaires reste chez votre secrétariat social ou votre comptable ; le système tient les contrats, les congés et les notes de frais. Les déclarations TVA, les fichiers SEPA et les factures électroniques sont produits comme des fichiers que vous transmettez, pas envoyés. La localisation couvre la Belgique, la France, le Royaume-Uni, le Luxembourg et les Pays-Bas. Le système n'est pas hébergé pour vous : votre intégrateur ou votre propre personne technique le fait tourner. Le stock FIFO est valorisé au coût moyen, les kits ne sont pas éclatés à la vente, et le report des congés est déclaré mais pas encore exécuté. La liste complète est sur la [page des limites](/docs/limitations).

:::faq
### Combien de temps prend le premier domaine ?
Pour un domaine avec des données propres, quelques semaines entre le premier import et l'arrêt du fichier, période en parallèle comprise. Le plus long est en général le nettoyage du fichier : des clients en double, des produits avec deux codes, des prix jamais mis à jour. Ce nettoyage vaut la peine quel que soit le système vers lequel vous allez.

### Pouvons-nous garder Excel pour le reporting ?
Oui, et vous devriez là où ça aide. Chaque liste du système s'exporte, et l'assistant répond aux questions directement depuis la comptabilité. La différence, c'est que le tableur devient une vue de la référence plutôt que la référence elle-même, si bien que personne ne le modifie pour faire sortir un chiffre.

### Que deviennent les anciens fichiers ?
Gardez-les, figés, comme archive de l'état des choses avant le déménagement. Une fois que le système a un mois d'historique à lui, personne ne les ouvrira plus, mais ils ne coûtent rien à conserver et ils tranchent toute discussion sur ce qui a été importé.

### Une seule personne connaît tous les fichiers. Est-ce un risque ?
Aujourd'hui, oui : si elle part, les formules partent avec elle. Après la migration, ce qu'elle sait est dans les enregistrements, les règles et l'historique du système, visible par quiconque a le droit de le voir. L'associer à la correspondance des colonnes transforme le risque en fondation de la migration.
:::
