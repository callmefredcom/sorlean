# Wees eigenaar van het systeem waarop uw bedrijf draait

Uw klanten, uw bestellingen, uw voorraad, uw facturen, uw mensen: die informatie en de regels die erover gaan, zijn het blijvende kapitaal van uw bedrijf. De toepassingen waarmee u ernaar kijkt, zijn dat niet. SORlean is op dat onderscheid gebouwd. Het geeft een bedrijf van 20 tot 50 mensen één volledig bedrijfssysteem dat het helemaal zelf bezit, en laat elke toepassing, en elke AI-agent, erop werken zonder dat ze een regel kunnen omzeilen.

## Het probleem met de gebruikelijke keuzes

Een groeiend bedrijf komt op hetzelfde kruispunt. De rekenbladen en het boekhoudpakket spreken elkaar tegen. Iemand stelt een pakket voor, en het bedrijf past zich een jaar lang aan aan hoe dat pakket vindt dat een bedrijf werkt, en betaalt per gebruiker voor dat voorrecht. Of iemand stelt maatwerk voor, en het bedrijf bouwt een jaar lang dingen opnieuw die elk bedrijf nodig heeft sinds de factuur bestaat: relaties, bestellingen, voorraad, dubbel boekhouden, btw, rechten, een auditspoor.

Beide wegen hebben dezelfde fout. De regels van het bedrijf zitten uiteindelijk in een toepassing: in de code van een leverancier die u niet kunt lezen, of in uw eigen code die niemand anders kan onderhouden. Vervang de toepassing en de regels gaan mee. Voeg een tweede toepassing, een koppeling of een agent toe, en elk daarvan moet u vertrouwen dat het regels respecteert die het niet kan zien.

## Wat SORlean anders doet

SORlean legt de regels op de ene plaats waar elke toepassing toch al langs moet: de databank. Een offerte kan niet bevestigd worden boven de kredietlimiet van een klant, een geboekte factuur kan niet meer gewijzigd worden, een verkoper ziet alleen zijn eigen bestellingen, een kostprijs is onzichtbaar voor een klant, omdat de databank weigert, niet omdat een scherm een knop verbergt. De interface om ermee te werken wordt uit dezelfde databank gegenereerd, zodat elke toepassing en elke agent vanaf het eerste verzoek dezelfde regels volgt.

Drie gevolgen die tellen voor een zaakvoerder:

- **U start volledig.** 285 tabellen en 257 bedrijfsacties dekken verkoop, aankoop, voorraad, productie, boekhouding met wettelijke jaarrekeningen voor vijf landen, personeel, projecten, kassa, een webshop en marketing. U bouwt alleen wat eigen is aan uw bedrijf.
- **U bezit alles.** De software is open source onder de MIT-licentie. Uw gegevens staan in een standaard PostgreSQL-databank die u met één opdracht kopieert. Verander van implementatiepartner, toepassing, hosting of land en het bedrijf gaat mee.
- **Toepassingen zijn inwisselbaar.** De webclient, de webshop, de AI-assistent en uw eigen apps zijn allemaal hoofden op hetzelfde lichaam. Vervang er één en de rest merkt er niets van.

## Waar de regels zitten, aanpak per aanpak

:::matrix Zes eigenschappen waar een zaakvoerder naar moet vragen, vijf manieren om aan een bedrijfssysteem te komen
Eigenschap | Rekenbladen | Pakket, per gebruiker | Boekhoudpakket + add-ons | Maatwerk | SORlean
Regels op één plaats, afgedwongen voor elke gebruiker en app | no | partial | no | partial | yes
Alles wat een bedrijf nodig heeft vanaf dag één | no | yes | partial | no | yes
U bezit de gegevens en kunt er intact mee vertrekken | partial | partial | partial | yes | yes
Nooit een vergoeding per gebruiker | yes | no | no | yes | yes
Wijzigen of uitbreiden zonder toestemming van de leverancier | yes | no | partial | yes | yes
AI-agenten werken onder dezelfde regels als mensen | no | partial | no | partial | yes
:::

Een woord over elke kolom. Rekenbladen hebben helemaal geen regels; het pakket dwingt zijn regels af in zijn eigen code en rekent per persoon; een boekhoudpakket bewaakt zijn boeken en laat alles wat ervoor komt over aan add-ons die die boeken niet delen; maatwerk dwingt af wat u hebt laten schrijven, en niets anders. SORlean dwingt de volledige set af in de databank en laat u uw eigen regels op dezelfde plaats toevoegen.

## Vijf beweringen die u zelf kunt nagaan

De demo op sorlean.com is een echt bedrijf, Northwind, met drie vennootschappen en een jaar geschiedenis. Meld u aan als negen verschillende mensen en controleer dit in een paar minuten:

1. **Een verkoper ziet alleen zijn eigen zaken.** Meld u aan als Sam, daarna als Maria, de verkoopverantwoordelijke. Dezelfde schermen, dezelfde gegevens, andere rijen.
2. **Eén actie zet drie afdelingen in beweging.** Bevestig een offerte als Sam: de levering wordt aangemaakt en de voorraad gereserveerd, hoewel Sam geen rechten heeft op het magazijn.
3. **Een klant ziet zijn documenten, niet uw kosten.** Meld u aan als de portaalklant: kostprijzen bestaan niet voor hem, op geen enkel niveau.
4. **Een agent mag kijken, niet aankomen.** De alleen-lezen agent wordt elke wijziging geweigerd door dezelfde regels die een mens weigeren.
5. **De boeken volgen de vennootschap.** Drie vennootschappen, drie landen, drie rekeningstelsels, één systeem.

## Wat SORlean niet is

Het is geen gehoste dienst: u draait het zelf, of uw implementatiepartner doet het voor u, op hosting die u beheert. Het is geen afgewerkt pakket waaraan u zich aanpast: de schermen bestaan, maar het product is het systeem eronder, en de verwachting is dat uw implementatiepartner de toepassingen bouwt of genereert die uw mensen nodig hebben. Het doet geen loonadministratie. Wettelijke bestanden, btw-aangiften, SEPA-betalingen en e-facturen, worden aangemaakt zodat u ze zelf indient. Lokalisatie bestaat voor België, Frankrijk, het Verenigd Koninkrijk, Luxemburg en Nederland. De volledige lijst staat op de [pagina met beperkingen](/docs/limitations) (in het Engels).

## Wat het kost

De software is gratis, zonder gebruikerslicenties en zonder abonnement. U betaalt voor implementatie, iteraties en onderhoud, afgebakend op uw bedrijf; voor een eenvoudige opzet komt dat in de buurt van de jaarkost van een abonnement per gebruiker, en de implementatiepartner verbindt zich ertoe nooit meer te kosten dan een junior medewerker per jaar. De [kostenpagina](/nl/cost) heeft een uitgewerkt voorbeeld en een vergelijker die u met uw eigen cijfers invult.

:::faq
### Is dit een ERP?
Het dekt wat een ERP dekt, van offerte tot jaarrekening, voor een bedrijf van 20 tot 50 mensen. Het verschil zit in waar de regels staan en wie het resultaat bezit: in een databank die van u is, niet in de toepassing van een leverancier die u huurt.

### Hebben we ontwikkelaars nodig om het te gebruiken?
Om het te gebruiken, nee: de webclient, de kassa en de webshop werken meteen. Om het aan uw bedrijf aan te passen, hebt u een implementatiepartner of een technisch iemand nodig, zoals bij elk systeem. Het verschil is dat het werk in gewone SQL staat die elke implementatiepartner kan lezen, en dat AI-codeeragenten de regels van het project vanaf dag één meekrijgen.

### Wat gebeurt er als we stoppen met de implementatiepartner?
Voor uw gegevens en uw regels verandert er niets. Ze staan in een standaard PostgreSQL-databank, met de software onder een open licentie, en de regels staan geschreven waar elke andere implementatiepartner ze kan lezen. Van partner veranderen is een overdracht, geen migratie.

### Is het af?
Geen enkel bedrijfssysteem is dat. Elk domein heeft zijn hoofdflow en is van begin tot eind getest; een aantal details is vereenvoudigd en staat open en bloot op de [pagina met beperkingen](/docs/limitations). De demo toont precies wat vandaag bestaat.
:::
