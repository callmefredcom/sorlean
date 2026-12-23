# Gérer une entreprise de 20 à 50 personnes dans un seul système

Les dirigeants d'entreprises de cette taille posent souvent la même question, avec les mêmes mots : « Pourquoi est-ce que je ne peux pas voir toute l'entreprise au même endroit ? » Ce guide y répond. À la fin, vous saurez quelles sont les huit choses qu'un système unique doit couvrir, pourquoi elles vont ensemble, à quels signes on reconnaît que vos outils actuels sont dépassés, ce que « un seul système » veut dire quand les règles vivent dans la base de données plutôt que dans une application, et comment voir tout cela fonctionner sur la démo en quelques minutes.

## La question, dans les mots du dirigeant

Ça arrive en général un vendredi. Un client demande si sa commande est partie. Les ventes disent oui, l'entrepôt dit demain, la facture est déjà envoyée. Personne ne ment ; chacun lit un outil différent. Le dirigeant veut une seule réponse et ne l'obtient pas sans trois coups de fil.

Le problème, ce ne sont pas les gens, et c'est rarement les outils pris un par un. Le logiciel comptable fait son travail ; le fichier de stock est bien tenu ; le CRM a tous les contacts. Le problème, c'est que chaque outil garde sa propre version des mêmes faits, et que rien ne les oblige à concorder. Le client, la commande, la livraison et la facture sont quatre enregistrements d'un même événement, conservés à quatre endroits.

## Les huit choses qu'un système unique doit couvrir

Une entreprise de 20 à 50 personnes fait en gros huit sortes de travail avec ses données. Un système unique doit couvrir les huit, parce que chacune alimente la suivante.

1. **Les tiers.** Clients, fournisseurs, les personnes chez chacun d'eux, leurs adresses, leurs numéros de TVA, leurs conditions de paiement. Tout le reste renvoie à un tiers.
2. **Les devis et les commandes.** Ce que vous avez proposé, ce que le client a accepté, à quel prix, pour quelle date de livraison. Une commande est une promesse, et le reste de l'entreprise travaille à la tenir.
3. **Le stock.** Ce qui est en rayon, ce qui est réservé pour des commandes confirmées, ce qui est en route depuis les fournisseurs, où ça se trouve. Pour un bureau de services, il s'agit de temps et de personnes plutôt que de marchandises, mais la question est la même : que pouvons-nous encore promettre ?
4. **Les achats.** Ce que vous avez demandé aux fournisseurs, ce qu'ils ont confirmé, ce qui est arrivé, ce qu'ils ont facturé. Le stock entre par ici ; la moitié du coût des marchandises aussi.
5. **La facturation et la comptabilité.** La facture, le paiement, la TVA, le grand livre. Toute autre activité finit ici, et c'est là-dessus que le fisc et la banque vous jugent.
6. **Le personnel.** Qui travaille ici, sous quel contrat, en congé quand, avec quelles notes de frais. Le personnel est le premier poste de coût et celui qui porte le plus de règles.
7. **Les projets ou la production.** Le travail lui-même : un projet avec des jalons et des heures pour un bureau de services, une nomenclature et des ordres de fabrication pour un fabricant. C'est ici que la promesse de la commande se tient.
8. **La vente directe.** La caisse, la boutique en ligne, ou les deux : les endroits où un client achète sans passer par un commercial. Elles doivent vendre à partir du même catalogue et du même stock que tout le monde.

Toutes les entreprises n'ont pas besoin des huit dès le premier jour. Un distributeur n'a pas de production ; une agence n'a pas de boutique. Mais chacune en a au moins cinq, et les cinq sont liées.

## Pourquoi elles vont ensemble

Prenez un événement et suivez-le. Un client confirme une commande de vingt chaises. Dans un seul système, confirmer la commande réserve vingt chaises dans l'entrepôt, crée la livraison et rend la commande facturable. Quand l'entrepôt expédie, la quantité livrée sur la commande change. Quand la facture est établie, elle reprend les lignes livrées, les prix convenus et le régime de TVA du client. Quand le paiement arrive de la banque, il est rapproché de la facture et le solde du client diminue.

Dans des outils séparés, chacune de ces étapes est une personne qui recopie des chiffres d'un écran à l'autre. Chaque copie est une occasion d'être en retard, de se tromper ou d'oublier. La commande dit vingt, la livraison dit dix-huit, la facture dit vingt, et personne ne s'en aperçoit avant le client.

Les huit domaines vont ensemble parce que les faits circulent entre eux. Un système qui les tient tous les huit peut faire découler l'étape suivante de la précédente sans que personne ne retape quoi que ce soit. Une collection d'outils ne le peut pas, si bons soient-ils pris un à un.

## Les signes que vos outils séparés sont dépassés

Vous n'avez pas besoin d'un consultant pour savoir quand c'est le moment. L'entreprise vous le dit.

- Le même fait est tapé à plus d'un endroit : le prix dans le devis et dans la facture, la livraison dans le fichier de stock et dans le carnet de commandes.
- Il existe deux versions d'un tableur et un débat sur celle qui a raison.
- Vous apprenez votre marge par le comptable, des semaines après la fin du mois.
- Un client s'est vu promettre un stock que vous n'aviez pas, ou a été facturé deux fois, ou pas du tout.
- Un nouveau collègue met des jours à trouver où sont les choses, parce que le savoir est dans les têtes et dans les boîtes mail.
- Quelqu'un tient un fichier « parallèle » parce que l'outil officiel ne peut pas contenir ce dont il a besoin.
- Vous ne pouvez pas répondre à « quels clients nous doivent le plus ? » sans demander à quelqu'un de construire un rapport.

Si vous en reconnaissez trois, la question n'est plus de savoir s'il faut changer, mais vers quoi. Le guide [Quitter les tableurs sans perdre ce qui marche](/fr/guides/leaving-spreadsheets) décrit le chemin concret.

## Ce que « un seul système » veut dire quand les règles vivent dans la base de données

Voici la partie qu'on ne dit presque jamais aux acheteurs. « Un seul système » est généralement compris comme une seule application : un identifiant, un menu, un éditeur. C'est une façon de faire, et elle a un coût. Les règles de votre entreprise, qui peut confirmer une commande, quand une facture peut être modifiée, ce qu'un client peut voir, finissent à l'intérieur du logiciel de l'éditeur. Changez de logiciel et les règles partent avec lui. Ajoutez une deuxième application, une boutique en ligne ou un outil d'IA, et il faut faire confiance à chacun pour respecter des règles qu'il ne voit pas.

SORlean donne à l'expression un autre sens. Un seul système, c'est un seul endroit où vivent les faits et les règles : une base de données PostgreSQL standard qui appartient à l'entreprise. Chaque application travaille sur cette base de données et est tenue par ses règles. Un commercial voit ses propres commandes parce que la base de données ne lui montre que ces lignes-là, quel que soit l'écran qu'il utilise. Une facture comptabilisée ne peut pas être modifiée parce que la base de données refuse, et non parce qu'un bouton est grisé. Un client connecté à son portail ne peut pas voir vos prix de revient parce que ces colonnes n'existent pas pour lui.

Pour un dirigeant, les conséquences pratiques sont au nombre de trois. D'abord, vous pouvez avoir plusieurs applications, le client web, une caisse, une boutique en ligne, une application mobile pour l'entrepôt, un assistant IA, et toutes concordent, parce que toutes lisent et écrivent les mêmes faits sous les mêmes règles. Ensuite, vous pouvez remplacer n'importe laquelle d'entre elles sans toucher aux règles. Enfin, un agent IA reçoit exactement le même traitement qu'une personne : c'est un utilisateur avec des droits, et la base de données lui refuse ce qu'elle refuse à n'importe qui d'autre. La [page « pourquoi »](/fr/why) expose l'argument et les chiffres, et la [page sur l'architecture](/docs/architecture) (en anglais) explique le mécanisme à qui veut le connaître.

## Quatre façons d'y arriver, côte à côte

:::matrix Cinq propriétés qu'un dirigeant devrait interroger, quatre façons de gérer l'entreprise
Propriété | Tableurs | Applications séparées | Suite, par utilisateur | SORlean
Un seul enregistrement de chaque fait, partagé par tous les services | no | no | yes | yes
L'étape suivante découle de la précédente sans rien retaper | no | partial | yes | yes
Règles appliquées quelle que soit l'application utilisée | no | no | partial | yes
Vous possédez les données et les règles et pouvez les emporter ailleurs | partial | partial | partial | yes
Aucune redevance par personne, ni aujourd'hui ni quand l'équipe grandit | yes | no | no | yes
:::

Un mot sur chaque colonne. Les tableurs sont gratuits, souples et sans aucune règle. Les applications séparées font chacune une chose bien et laissent les raccords aux personnes. Une suite donne un seul enregistrement et un seul flux, avec les règles dans le code de l'éditeur et une redevance pour chaque personne qui a besoin d'un accès. SORlean donne un seul enregistrement et un seul flux, avec les règles dans une base de données qui vous appartient et aucune licence par utilisateur à payer.

## À quoi ressemble une journée

Le matin : la responsable des ventes ouvre la liste des commandes et voit tout le portefeuille de l'entreprise ; un commercial ouvre la même liste et ne voit que les siennes. Un devis est confirmé ; l'entrepôt voit une nouvelle livraison à préparer, avec le stock déjà réservé. À midi : la marchandise d'un fournisseur arrive et est scannée à la réception ; la quantité reçue sur le bon de commande se met à jour et la facture fournisseur peut être préparée à partir de là. L'après-midi : le comptable importe l'extrait de compte, rapproche les paiements des factures et voit qui doit encore payer. Le responsable RH approuve une demande de congé ; les notes de révision salariale sur un contrat restent invisibles pour tous les autres. Le soir : le dirigeant demande à l'assistant « quels clients nous doivent le plus ? » et obtient la réponse depuis la comptabilité, sous ses propres droits, avec la requête affichée.

Rien de tout cela ne demande à quelqu'un de retaper quoi que ce soit, et rien ne dépend de l'écran que chacun a utilisé.

## Comment le voir sur la démo

La démo est une vraie entreprise, Northwind, un distributeur belge de mobilier de bureau et de matériel informatique avec une filiale française et une filiale britannique, et un an d'historique. Vous pouvez vous connecter sous neuf identités différentes, et rien de ce que vous faites ne peut la casser.

- Connectez-vous comme [Sam](/app/signin?as=sam&tour=rls&next=/app/r/sales/sales_orders), un commercial, et ouvrez les commandes. Puis connectez-vous comme Maria, la responsable des ventes, et ouvrez la même liste : plus de lignes, même écran.
- Comme Sam, confirmez un devis en brouillon et regardez une livraison apparaître dans un entrepôt sur lequel Sam n'a aucun droit. Une seule action a fait bouger les ventes et le stock ensemble.
- Connectez-vous comme [Margaret, chez Globex](/app/signin?as=globex&tour=portal&next=/app/r/sales/sales_orders), une cliente, et cherchez un prix de revient. Il n'y en a aucun à trouver.
- Connectez-vous comme [Olivia](/app/signin?as=admin&tour=companies&next=/app/r/accounting/journal_entries), l'administratrice, et passez d'une société à l'autre : trois pays, trois plans comptables, un seul système.
- Connectez-vous comme [Maria](/app/signin?as=maria&tour=assistant&next=/app/assistant) et posez à l'assistant une question sur la comptabilité.

Les douze scénarios sont listés [sur la page d'accueil](/#try). Si vous préférez commencer avec votre propre entreprise plutôt qu'avec Northwind, l'[assistant de paramétrage](/app/setup?preset=full) en crée une en quelques minutes avec les modules que vous choisissez.

## Ce que ce guide ne couvre pas

SORlean ne fait pas la paie ; le domaine du personnel s'arrête aux contrats, aux congés, aux présences et aux notes de frais, et la paie reste chez votre secrétariat social ou votre comptable. Les déclarations TVA, les fichiers de paiement SEPA et les factures électroniques sont produits pour que vous les transmettiez ; le système ne les envoie pas lui-même. La localisation existe pour la Belgique, la France, le Royaume-Uni, le Luxembourg et les Pays-Bas. Ce n'est pas un service hébergé : vous ou votre intégrateur le faites tourner sur un hébergement que vous contrôlez. Les écrans existent et sont testés, mais la plupart des entreprises reçoivent des écrans façonnés pour leur propre travail. Le FIFO est valorisé au coût moyen, il n'y a pas de planification de capacité, et la boutique en ligne est livrée avec un parcours de paiement de test plutôt qu'avec un prestataire de paiement. La liste complète est sur la [page des limites](/docs/limitations).

:::faq
### Faut-il tout migrer d'un coup ?
Non, et la plupart des entreprises ne devraient pas le faire. Commencez par le domaine qui fait le plus mal, en général les commandes et le stock ou la facturation, et gardez les autres outils en service à côté. Comme chaque domaine de SORlean partage les mêmes tiers et les mêmes produits, chaque domaine ajouté plus tard rejoint ceux qui sont déjà là sans seconde migration.

### Nous sommes un bureau de services sans stock. « Un seul système » nous concerne-t-il quand même ?
Oui. Pour un bureau de services, les huit domaines deviennent les tiers, les devis et les commandes, les projets et les heures, l'achat de sous-traitance, la facturation du temps presté, le personnel et la comptabilité. Le flux est le même : une commande confirmée ouvre un projet, les heures encodées deviennent des lignes de facture, la facture arrive au grand livre. Le [modèle « services »](/app/setup?preset=services) de l'assistant de paramétrage crée une entreprise de cette façon.

### En quoi est-ce différent d'acheter une suite ?
Une suite vous donne aussi un seul enregistrement et un seul flux. Les différences tiennent à l'endroit où vivent les règles et à ce que vous payez. Dans une suite, les règles sont dans le code de l'éditeur et chaque personne qui a besoin d'un accès coûte une licence. Dans SORlean, les règles sont dans une base de données qui vous appartient, lisible par n'importe quel intégrateur, et le logiciel est gratuit : vous payez le travail qui l'adapte à votre entreprise. La [page des coûts](/fr/cost) propose un exemple chiffré.

### Qui le fait tourner au quotidien ?
Vos collaborateurs l'utilisent comme n'importe quel autre système de gestion. Une personne technique, votre intégrateur ou votre propre informaticien, l'héberge, tient les sauvegardes et applique les mises à jour. C'est le même arrangement que celui que vous avez aujourd'hui pour votre logiciel comptable et votre site web, à une différence près : les données et les règles sont à vous, dans une base de données standard, et un changement de partenaire est une passation plutôt qu'une migration.
:::
