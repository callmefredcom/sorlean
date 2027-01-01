# Possédez votre système de gestion et vos données

Vos clients, vos commandes, votre stock, vos factures, vos collaborateurs : ces informations et les règles qui les gouvernent sont les actifs durables de votre entreprise. Les applications qui servent à les consulter ne le sont pas. SORlean repose sur cette distinction. Il donne à une PME de 20 à 50 personnes un système de référence complet, qui lui appartient entièrement, et laisse chaque application, et chaque agent IA, y travailler sans pouvoir contourner une règle.

## Le problème des choix habituels

Une entreprise qui grandit arrive au même carrefour. Les tableurs et le logiciel comptable cessent de dire la même chose. Quelqu'un propose une suite, et l'entreprise passe un an à s'adapter à l'idée que la suite se fait d'une entreprise, en payant par utilisateur pour ce privilège. Ou quelqu'un propose un développement sur mesure, et l'entreprise passe un an à reconstruire ce dont toute entreprise a besoin depuis qu'il existe des factures : des tiers, des commandes, du stock, une comptabilité en partie double, des taxes, des permissions, une piste d'audit.

Les deux voies ont le même défaut. Les règles de l'entreprise finissent dans une application : dans le code d'un éditeur que vous ne pouvez pas lire, ou dans votre propre code que personne d'autre ne sait maintenir. Changez d'application et les règles partent avec elle. Ajoutez une deuxième application, une intégration ou un agent, et il faut faire confiance à chacun pour respecter des règles qu'il ne voit pas.

## Ce que SORlean fait autrement

SORlean place les règles au seul endroit par lequel toute application doit de toute façon passer : la base de données. Un devis ne peut pas être confirmé au-delà de la limite de crédit d'un client, une facture comptabilisée ne peut plus être modifiée, un commercial ne voit que ses propres commandes, un prix de revient est invisible pour un client, parce que la base de données refuse, et non parce qu'un écran cache un bouton. L'interface qui sert à y travailler est générée à partir de la même base de données, si bien que chaque application et chaque agent obéit aux mêmes règles dès sa première requête.

Trois conséquences comptent pour un dirigeant :

- **Vous partez complet.** 296 tables et 265 actions métier couvrent les ventes, les achats, le stock, la production, la comptabilité avec les états légaux de cinq pays, le personnel, les projets, la caisse, une boutique en ligne et le marketing. Vous ne construisez que ce qui est propre à votre entreprise.
- **Tout vous appartient.** Le logiciel est open source sous licence MIT. Vos données sont dans une base PostgreSQL standard que vous copiez en une commande. Changez d'intégrateur, d'application, d'hébergeur ou de pays : l'entreprise vous suit.
- **Les applications sont interchangeables.** Le client web, la boutique en ligne, l'assistant IA et vos propres applications sont autant de têtes sur le même corps. Remplacez-en une et rien d'autre ne s'en aperçoit.

## Où vivent les règles, approche par approche

:::matrix Six propriétés qu'un dirigeant devrait interroger, cinq façons de se doter d'un système de gestion
Propriété | Tableurs | Suite, par utilisateur | Logiciel comptable + compléments | Développement sur mesure | SORlean
- Règles en un seul endroit, appliquées à chaque utilisateur et chaque application | no | partial | no | partial | yes
- Tout ce dont une entreprise a besoin dès le premier jour | no | yes | partial | no | yes
- Vous possédez les données et pouvez partir avec, intactes | partial | partial | partial | yes | yes
- Aucune redevance par utilisateur, jamais | yes | no | no | yes | yes
- Modifier ou étendre sans la permission de l'éditeur | yes | no | partial | yes | yes
- Les agents IA agissent sous les mêmes règles que les personnes | no | partial | no | partial | yes
:::

Un mot sur chaque colonne. Les tableurs n'ont aucune règle ; la suite applique ses règles dans son propre code et facture par personne ; le logiciel comptable tient ses livres et laisse tout l'amont à des compléments qui ne les partagent pas ; le sur mesure applique ce que vous avez payé pour faire écrire, et rien d'autre. SORlean applique l'ensemble complet dans la base de données et vous laisse y ajouter les vôtres au même endroit.

## Cinq affirmations que vous pouvez vérifier vous-même

La démo sur sorlean.com est une vraie entreprise, Northwind, avec trois entités juridiques et un an d'historique. Connectez-vous sous neuf identités différentes et vérifiez ceci en quelques minutes :

1. **Un commercial ne voit que ses propres affaires.** Connectez-vous comme Sam, puis comme Maria, la responsable des ventes. Mêmes écrans, mêmes données, pas les mêmes lignes.
2. **Une action fait bouger trois services.** Confirmez un devis comme Sam : la livraison est créée et le stock réservé, alors que Sam n'a aucun droit sur l'entrepôt.
3. **Un client voit ses documents, pas vos coûts.** Connectez-vous comme le client du portail : les prix de revient n'existent pas pour lui, à aucun niveau.
4. **Un agent peut regarder mais pas toucher.** L'agent en lecture seule se voit refuser chaque modification par les mêmes règles qui la refusent à une personne.
5. **La comptabilité suit l'entreprise.** Trois sociétés, trois pays, trois plans comptables, un seul système.

## Ce que SORlean n'est pas

Ce n'est pas un service hébergé : vous le faites tourner, ou votre intégrateur le fait pour vous, sur un hébergement que vous contrôlez. Ce n'est pas une suite finie à laquelle s'adapter : les écrans existent, mais le produit est le système de référence, et l'on attend de votre intégrateur qu'il construise ou génère les applications dont vos équipes ont besoin. Il ne fait pas la paie. Les fichiers légaux, déclarations TVA, paiements SEPA et factures électroniques, sont produits pour que vous les transmettiez. La localisation existe pour la Belgique, la France, le Royaume-Uni, le Luxembourg et les Pays-Bas. La liste complète est sur la [page des limites](/docs/limitations) (en anglais).

## Ce que ça coûte

Le logiciel est gratuit, sans licence par utilisateur ni abonnement. Vous payez la mise en place, les itérations et la maintenance, dimensionnées à votre entreprise ; pour une mise en place simple, cela rivalise avec le coût annuel d'un abonnement par utilisateur, et l'intégrateur s'engage à ne jamais dépasser le coût annuel d'un employé junior. La [page des coûts](/fr/cost) propose un exemple chiffré et un comparateur à remplir avec vos propres chiffres.

:::faq
### Est-ce un ERP ?
Il couvre ce qu'un ERP couvre, du devis aux comptes annuels, pour une PME de 20 à 50 personnes. La différence tient à l'endroit où vivent les règles et à qui possède le résultat : une base de données qui vous appartient, et non l'application d'un éditeur que vous louez.

### Faut-il des développeurs pour l'utiliser ?
Pour l'utiliser, non : le client web, la caisse et la boutique fonctionnent tels quels. Pour l'adapter à votre entreprise, il vous faut un intégrateur ou une personne technique, comme pour n'importe quel système. La différence, c'est que le travail se fait en SQL lisible par n'importe quel intégrateur, et que les agents IA de programmation reçoivent les règles du projet dès le premier jour.

### Que se passe-t-il si nous arrêtons de travailler avec l'intégrateur ?
Rien ne change pour vos données ni pour vos règles. Elles sont dans une base PostgreSQL standard, le logiciel est sous licence libre, et les règles sont écrites là où tout autre intégrateur peut les lire. Changer de partenaire est une passation, pas une migration.

### Est-ce terminé ?
Aucun système de référence ne l'est. Chaque domaine a son flux principal, testé de bout en bout ; plusieurs détails sont simplifiés et listés ouvertement sur la [page des limites](/docs/limitations). La démo montre exactement ce qui existe aujourd'hui.
:::
