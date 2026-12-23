# À qui appartiennent vos données d'entreprise, et que se passe-t-il quand vous partez

Tous les éditeurs vous diront que vos données sont à vous. Peu vous diront ce que cela veut dire le jour où vous cessez de payer. Ce guide parcourt la sortie de trois sortes de systèmes, explique la différence entre un « export » et une copie de la base de données, vous donne les cinq questions à poser à tout éditeur avant de signer, et dit comment SORlean répond à chacune. Lisez-le avant de choisir un système, pas après.

## La question que personne ne pose à la démo

Une entreprise de 20 à 50 personnes changera de système de gestion peut-être deux fois en vingt ans. Chaque changement se fait sous pression : un éditeur a augmenté ses prix, un produit a été abandonné, un intégrateur ne répond plus, l'entreprise a été rachetée ou en a racheté une autre. À ce moment-là, la question n'est pas « que fait le nouveau système ? » mais « que pouvons-nous emporter ? »

La réponse dépend d'une décision prise des années plus tôt, à la démo, quand personne ne l'a posée. À qui appartiennent les données, sous quelle forme, avec quoi d'attaché, et que faut-il pour les faire tourner ailleurs ?

## Trois sorties

**Quitter une suite hébergée.** Vous payez par utilisateur un produit que l'éditeur fait tourner. Quand vous partez, le contrat vous accorde une période pour exporter. L'export est un ensemble de fichiers, en général un par type d'enregistrement : clients, produits, commandes, factures. Les écrans, les rapports, les workflows et les règles que vous avez passé deux ans à paramétrer sont à l'éditeur et restent chez lui. L'historique de qui a changé quoi est parfois exportable, souvent pas. Passé le délai, votre compte est supprimé, et la seule copie des dix dernières années de votre entreprise, ce sont les fichiers sur un portable.

**Quitter un logiciel comptable en ligne.** La comptabilité est la donnée la plus réglementée de l'entreprise et la plus susceptible d'être contrôlée des années plus tard. L'export vous donne le grand livre sous forme de lignes et les factures en PDF. Les liens entre eux, quel paiement a soldé quelle facture, quelle ligne bancaire a été rapprochée de quoi, sont souvent perdus ou réduits à un numéro de référence. Les règles de l'outil sur ce qui pouvait être modifié et quand ont disparu. Le nouvel outil importe des soldes d'ouverture et repart de là ; le détail des années précédentes vit dans les fichiers, lisibles aussi longtemps que leur format l'est.

**Quitter un système que vous faites tourner vous-même.** La base de données est à vous. La sortie, c'est une copie de celle-ci, prise en une commande, et la seule question est de savoir si un autre système ou un autre intégrateur peut la lire. Si le système est open source, dans une base de données standard, avec les règles écrites là où un lecteur peut les voir, la réponse est oui, et la sortie est une passation. Si le système est un code sur mesure écrit par un seul développeur, la base de données est à vous, mais la compréhension ne l'est peut-être pas.

## Ce qu'un « export » vous donne, et ce qu'une copie de la base de données vous donne

Ces deux mots sont employés comme s'ils voulaient dire la même chose. Ce n'est pas le cas.

Un **export** est un ensemble de tables sous forme de tableurs ou de fichiers texte. Vous obtenez les lignes. Vous perdez généralement quatre choses.

- **Les liens.** Une ligne de facture renvoyait à un produit, à un client et à une commande. Dans l'export, elle porte leurs noms ou leurs codes, et le nouveau système doit les faire correspondre à nouveau, ce qui échoue pour chaque produit renommé et chaque client en double.
- **L'historique.** Qui a changé le prix, quand, à partir de quelle valeur. La plupart des exports donnent l'enregistrement tel qu'il est maintenant, pas comment il en est arrivé là.
- **Les règles.** Une facture comptabilisée ne pouvait pas être modifiée ; un commercial ne voyait que ses propres commandes ; une commande au-dessus de la limite de crédit demandait une approbation. Rien de tout cela n'est dans un fichier de lignes. Le nouveau système a ses propres règles, ou aucune.
- **Le contexte.** Les notes, les pièces jointes, les approbations, le courriel qui accompagnait le devis. Certains exports les incluent ; beaucoup non.

Une **copie de la base de données**, c'est le tout : chaque table, chaque lien entre elles tel que la base de données le tenait, chaque règle sous forme de fonction ou de contrainte lisible, chaque ligne d'historique du journal d'audit, chaque référence de pièce jointe. Restaurez-la sur un autre serveur et l'entreprise est là, avec ses règles, exactement comme elle était. La différence n'est pas une finesse technique. C'est de savoir si, dans cinq ans, vous pourrez prouver ce qui s'est passé et continuer à travailler pendant que vous décidez de la suite.

:::matrix Ce que vous avez le lendemain de votre départ, par type de système
Ce que vous gardez | Suite hébergée | Logiciel comptable en ligne | Autogéré, code fermé | SORlean
Les enregistrements, sous forme de lignes | yes | yes | yes | yes
Les liens entre enregistrements, intacts | partial | partial | yes | yes
L'historique de chaque changement | partial | no | partial | yes
Les règles métier, lisibles | no | no | partial | yes
Le logiciel, pour continuer à le faire tourner | no | no | partial | yes
Délai pour tourner ailleurs | des mois | des mois | dépend du développeur | des heures pour les données, une passation pour le reste
:::

La matrice parle de types de systèmes, pas de produits nommés ; un éditeur donné peut faire mieux ou moins bien que sa colonne. C'est exactement pourquoi les questions ci-dessous valent la peine d'être posées.

## Cinq questions à poser à tout éditeur

Posez-les à la démo, par écrit, et gardez les réponses.

1. **Sous quel format récupérons-nous nos données quand nous partons ?** Des fichiers par table, ou une copie complète de la base de données ? Si ce sont des fichiers, dans quel format, et toutes les tables sont-elles comprises, y compris les paramètres, les notes et les pièces jointes ?
2. **Les liens entre enregistrements survivent-ils ?** Une ligne de facture renvoie-t-elle encore à son produit et à sa commande, par une clé qui correspondra, ou seulement par un nom ?
3. **Recevons-nous l'historique ?** Chaque modification de chaque enregistrement, avec qui et quand, ou seulement l'état actuel ?
4. **Recevons-nous les règles ?** Les permissions, les seuils d'approbation, les états par lesquels passe un document : pouvons-nous les lire, et un autre système pourrait-il les appliquer ?
5. **Combien de temps avant de tourner ailleurs ?** Avec quoi, géré par qui, et que vous payons-nous pendant la transition ?

Un éditeur qui répond clairement aux cinq est un éditeur que vous pouvez quitter, ce qui est la meilleure raison de rester.

## Comment SORlean répond à chacune

**Le format.** Vos données sont dans une base de données PostgreSQL standard que vous ou votre intégrateur faites tourner sur un hébergement que vous contrôlez. Une copie, c'est une commande, et le résultat se restaure sur n'importe quel serveur PostgreSQL. Il n'y a pas d'étape d'export parce qu'il n'y a rien d'où exporter : la base de données, c'est l'entreprise.

**Les liens.** Chaque référence entre enregistrements est une vraie référence de base de données, tenue par la base de données, et elle vient avec la copie. Une ligne de facture dans la copie renvoie au même produit, au même client et à la même commande qu'avant.

**L'historique.** Chaque modification d'un enregistrement audité est écrite dans un journal auquel on ne peut qu'ajouter : qui a changé quel champ, de quelle valeur à quelle valeur, quand, et, quand c'est un agent IA qui l'a fait, quel agent, quelle clé et quelle personne en répondait. Le journal est une table de la même base de données et vient avec la copie. Sur la démo, changez l'adresse e-mail d'un contact en tant que [Maria](/app/signin?as=maria&tour=history&next=/app/r/core/parties) et ouvrez l'onglet Historique pour voir une entrée s'écrire.

**Les règles.** Les règles sont dans la base de données sous forme de fonctions et de contraintes lisibles, avec, sur chaque table et chaque colonne, un commentaire qui dit à quoi elle sert. Un autre intégrateur ouvre le schéma et lit ce que l'entreprise impose. La [référence du schéma](/docs/schema) (en anglais) est générée depuis la base de données en service et montre la même chose dans un navigateur.

**Le logiciel.** SORlean est open source sous licence MIT. La licence vous permet de l'utiliser, de le modifier et de le garder sans la permission de personne. Il n'y a pas d'environnement propriétaire : il lui faut PostgreSQL et un processus Python, tous deux librement disponibles. Si le projet s'arrêtait demain, votre copie continuerait de tourner et n'importe quel intégrateur pourrait la maintenir.

**Le délai.** Des heures pour les données, parce que la copie, c'est les données. Une passation pour le reste : un nouvel intégrateur lit le schéma, la documentation livrée avec le dépôt et les instructions écrites pour les agents de programmation, et reprend sans migration.

## Le journal d'audit comme preuve

Une conséquence mérite son propre paragraphe. Parce que l'historique vient avec la copie, et parce qu'il consigne chaque modification des enregistrements qui comptent avec qui, quand et à partir de quoi, la base de données est aussi la preuve. Un réviseur qui demande pourquoi une facture porte ce montant voit qui l'a fixé. Un litige avec un client sur une quantité livrée se règle à partir de l'enregistrement du mouvement de stock. La question de savoir si c'est une personne ou un agent qui a comptabilisé une écriture trouve sa réponse dans l'écriture elle-même. Les secrets n'entrent jamais dans le journal, et les clients ne voient jamais ces colonnes. La [page « pourquoi »](/fr/why) range ceci parmi les cinq affirmations que vous pouvez vérifier sur la démo.

## Ce que ce guide ne couvre pas

Posséder la base de données, c'est la faire tourner, ou la faire tourner par votre intégrateur ; SORlean n'est pas un service hébergé. Une copie vaut ce que vaut la routine de sauvegarde derrière elle, qui fait partie de la maintenance que votre intégrateur assure. Les pièces jointes stockées dans un espace de fichiers extérieur viennent avec leurs références, et les fichiers eux-mêmes suivent votre arrangement avec cet espace. Les fichiers légaux, déclarations TVA, paiements SEPA et factures électroniques, sont produits comme des fichiers que vous transmettez et conservés comme pièces jointes ; la trace de la transmission reste chez celui qui l'a effectuée. La localisation couvre cinq pays. La liste complète est sur la [page des limites](/docs/limitations).

:::faq
### Si les données sont à nous de toute façon, pourquoi la licence du logiciel compte-t-elle ?
Parce que des données sans le logiciel qui les comprend, c'est un tas de tables. Une licence MIT veut dire que vous pouvez continuer à faire tourner le logiciel qui lit vos données aussi longtemps que vous voulez, le modifier et le confier à un autre intégrateur, sans rien demander à personne. Une licence propriétaire s'arrête avec le contrat, et avec elle la possibilité d'ouvrir vos propres enregistrements dans le système qui les a produits.

### Nous ne sommes pas techniques. Qui prend la copie ?
Votre intégrateur, dans le cadre de la maintenance, et une sauvegarde est la même opération faite chaque nuit. Vous devriez demander à en voir une restaurée une fois par an, sur un serveur de test, et à ce qu'on vous y montre votre propre entreprise. Cet exercice de dix minutes est la preuve que la sortie fonctionne.

### L'hébergeur possède-t-il quelque chose ?
Non. La base de données tourne sur un compte à votre nom, chez un hébergeur que vous choisissez. L'hébergeur stocke les octets et facture le serveur ; il n'a aucun droit sur les données et aucun rôle dans le logiciel. Passer chez un autre hébergeur, c'est une copie et une restauration.

### Que devient l'historique si nous changeons d'intégrateur ?
Rien. L'historique, ce sont des lignes dans votre base de données, et le nouvel intégrateur en hérite avec tout le reste. La passation consiste à lire le schéma et la documentation, qui sont tous deux livrés avec le logiciel, plutôt qu'à migrer quoi que ce soit.
:::
