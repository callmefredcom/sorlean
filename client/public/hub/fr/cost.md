# Ce que coûte SORlean

SORlean lui-même est gratuit. Pas de licence par utilisateur, pas d'abonnement, pas de redevance, ni aujourd'hui ni plus tard, et le logiciel ne coûte pas plus cher quand votre équipe grandit. Ce que vous payez, c'est le travail : la mise en place, les itérations et la maintenance, dimensionnées à votre entreprise plutôt que facturées au nombre de têtes.

## Logiciel gratuit, travail payant

Tout système de gestion a quatre sortes de coûts : le logiciel, la mise en place, le suivi dans la durée et le temps de vos propres collaborateurs. Les produits facturés par utilisateur cachent une bonne part du premier dans le troisième : l'abonnement, c'est aussi le support. Avec SORlean, le premier est nul et les trois autres sont visibles et à votre main.

- **La mise en place.** Créer votre société, vos plans comptables et vos taxes, vos produits et vos clients, les écrans dont vos équipes ont besoin, les connexions avec votre banque, votre boutique ou vos fournisseurs. Le périmètre se décide ensemble et se chiffre comme un projet.
- **Les itérations.** Ce que l'entreprise découvre qu'il lui faut une fois que ça tourne : une nouvelle règle d'approbation, un rapport, un prix propre à un client, une connexion avec un nouveau partenaire. Petites, fréquentes, facturées au fil de l'eau.
- **La maintenance.** L'hébergement (une base PostgreSQL gérée et un petit serveur coûtent quelques dizaines d'euros par mois), les mises à jour, les sauvegardes et quelqu'un à appeler. Un budget annuel, pas une redevance par personne.

Pour une mise en place simple, ce total rivalise avec le coût annuel d'un abonnement du commerce, même pour une petite équipe. À la différence de l'abonnement, il achète un système façonné pour votre entreprise, et qui vous appartient.

## L'engagement de l'intégrateur

ADSYME, l'intégrateur derrière SORlean, chiffre son travail contre un seul repère : le coût annuel de la mise en place, des itérations et de la maintenance ne dépasse jamais le coût annuel, charges comprises, d'un employé junior, alors que le support que vous recevez est celui d'un senior. Le système est le collègue qui ne part jamais : avec le temps, il travaille comme un employé numérique qui aide vos collaborateurs et vos agents IA à faire leur travail, et il grandit avec l'entreprise sans nouvelle licence.

## Un exemple chiffré

Vingt-cinq personnes, cinq ans. La colonne « par utilisateur » reprend un abonnement de milieu de gamme et les fourchettes de mise en place publiées pour les PME belges ; la colonne SORlean reprend un périmètre indicatif qu'ADSYME proposerait à une entreprise de cette taille. Changez n'importe quel chiffre ci-dessous et les totaux suivent.

:::cost
- currency | €
- seats | 25 | Personnes qui ont besoin d'un accès
- alt_per_seat | 60 | Abonnement par personne et par mois
- alt_setup | 15000 | Mise en place de l'alternative
- alt_support | 3000 | Son contrat de support annuel
- sor_setup | 18000 | Mise en place de SORlean (périmètre défini)
- sor_care | 15000 | Itérations et maintenance SORlean par an, hébergement compris
- years | 5 | Années
- ceiling | 45000 | Employé junior par an, charges comprises
- caption | La même entreprise, deux voies, sur cinq ans
- legend_alt | Un abonnement par utilisateur
- legend_sor | SORlean : logiciel gratuit, travail payant
- legend_horizon | Horizon et repère
- h_alt | Abonnement par utilisateur
- h_sor | SORlean
- l_software | Logiciel
- l_setup | Mise en place
- l_care | Support, itérations et maintenance
- l_total | Total sur la période
- l_alt_total | Voie abonnement, total
- l_sor_total | Voie SORlean, total
- l_alt_year | Voie abonnement, par an
- l_sor_year | Voie SORlean, par an
- l_ceiling_check | Le coût annuel de SORlean reste sous le plafond de l'employé junior
- yes | oui
- no | non
- note | Fourchettes du marché : 50 à 150 € par utilisateur et par mois et 15 000 à 50 000 € de mise en place pour une PME belge de 10 personnes (ADEBO, novembre 2026) ; 10 000 à 75 000 USD par an de logiciel et 15 000 à 150 000 USD de mise en place pour 1 à 50 utilisateurs (ERP Research, 2026). Sources consultées en décembre 2026. Les chiffres SORlean sont indicatifs : c'est votre périmètre qui les fixe.
:::

Deux choses que le tableau ne montre pas. La ligne logiciel de la voie abonnement grossit à chaque personne que vous engagez ; celle de la voie SORlean reste à zéro. Et la dépense de la voie SORlean achète des changements à un système qui vous appartient : une itération payée la deuxième année est encore à vous la dixième.

## Ce qui n'est pas dans le chiffre

Le temps de vos propres collaborateurs, que toute voie coûte. La relecture du pack de localisation par votre comptable ou votre fiduciaire avant d'y tenir une comptabilité légale. Les services extérieurs que vous choisissez de connecter, comme un point d'accès de facturation électronique ou un prestataire de paiement, qui vous facturent directement. Et, quelle que soit la voie, le coût d'un mauvais périmètre : la façon la plus courante de voir un projet déraper est de décider ce qu'il doit faire une fois le travail commencé, et c'est pourquoi la mise en place est délimitée avant d'être chiffrée.

:::faq
### Pourquoi le logiciel est-il gratuit ?
Parce que la valeur est dans le système de référence et dans le travail qui l'adapte à une entreprise, pas dans la location du code. SORlean est open source sous licence MIT pour que toute entreprise et tout intégrateur puissent construire dessus, et pour que les entreprises qui tournent dessus ne soient jamais liées à un seul fournisseur.

### Pouvons-nous le faire tourner sans intégrateur ?
Oui, si vous avez une personne technique : l'installation prend quelques minutes et la documentation (en anglais) est écrite autant pour les personnes que pour les agents IA de programmation. La plupart des PME de 20 à 50 personnes préfèrent un partenaire pour le périmètre, le paramétrage comptable et les premiers écrans, puis gardent un petit budget annuel pour les itérations.

### Combien coûte l'hébergement ?
Une base PostgreSQL gérée et un petit serveur, sauvegardes comprises, coûtent quelques dizaines d'euros par mois chez les hébergeurs que SORlean documente. Le déploiement tient en un fichier ; votre intégrateur ou votre propre équipe le fait tourner sur un compte qui vous appartient.

### Comment tenez-vous le coût annuel sous le plafond ?
Par le périmètre : la mise en place est décidée avant d'être chiffrée, les itérations sont petites et convenues une à la fois, et la structure de la base de données fait de la plupart des changements une affaire d'une table, d'une règle et d'un test plutôt qu'un projet. Quand une demande ferait dépasser le plafond sur l'année, vous le savez avant, pas après.
:::
