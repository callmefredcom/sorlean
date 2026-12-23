# SORlean voor groothandels en verdelers

Een groothandel leeft van de kloof tussen wat klanten bestellen en wat in het magazijn ligt. Deze pagina volgt één dag van dat werk op de live demo, Northwind Trading, zelf een verdeler: van offerte tot betaling, aankopen en ontvangsten, voorraad en herbevoorrading, leveringen, facturatie en betaling, de bank, en de boeken van drie vennootschappen. Op het einde weet u wat vandaag draait, wat u zou toevoegen, waar de grenzen liggen en wat het zou kosten.

## Het bedrijf

Northwind Trading verkoopt kantoormeubilair, IT-materiaal en keukenbenodigdheden aan bedrijven, met installatie en werkplekadvies erbij. Het zijn drie vennootschappen: de Belgische moedervennootschap in Brussel, met het magazijn in Antwerpen en alle afdelingen, en twee verkoopdochters, Northwind France SAS in Lyon en Northwind Trading UK Ltd in Birmingham, die haar boeken in pond houdt. In de groep werken een dertigtal mensen: een verkoopteam, een magazijnverantwoordelijke, een aankoper, een boekhouder, een personeelsverantwoordelijke en de mensen die installeren wat verkocht is.

Wat pijn doet in zo'n bedrijf, is bekend. Offertes worden in het ene programma geschreven en bestellingen in het andere ingetikt. Het magazijn hoort van een verkoop wanneer iemand komt aanlopen. Bijbestellen hangt af van het geheugen van één persoon. De boekhouder tikt facturen over en punt de banklijnen op het einde van de maand met de hand af. Elke dochter heeft haar eigen rekenblad, en de groep consolideren is een weekend werk. Elke overdracht tussen afdelingen is een plaats waar de cijfers van elkaar kunnen afwijken.

## Een dag op SORlean

De demo heeft een jaar geschiedenis, negen mensen om als aan te melden, en niets wat u doet kan ze breken. De demo is in het Engels; de schermen en knoppen hieronder heten zoals u ze daar ziet. Volg de dag in de volgorde waarin het werk gebeurt.

**'s Morgens: de pipeline en de offertes.** Meld u aan als Sam Claes, een verkoper, en open [Quotations & Orders](/app/signin?as=sam&next=/app/r/sales/sales_orders). Sam ziet zijn eigen offertes en bestellingen en de niet-toegewezen, meer niet; meld u aan als Maria Janssens, de verkoopverantwoordelijke, en [hetzelfde scherm](/app/signin?as=maria&next=/app/r/sales/sales_orders) toont elke bestelling van de groep, die van de dochters inbegrepen. Niemand heeft een filter ingesteld: de databank toont elke persoon wat zijn rol toelaat. Open als Sam een offerte in ontwerp: de lijnen dragen de prijs uit de prijslijst en de Belgische btw, en de totalen werden berekend toen de lijnen bewaard werden. Niemand tikt een totaal in.

**Een bestelling bevestigen.** Druk op **Confirm** bij een offerte in ontwerp. De bestelling is bevestigd, er is een levering aangemaakt in het magazijn in Antwerpen en de voorraad is gereserveerd, hoewel Sam geen enkel recht heeft op het magazijn. De actie heeft Sams recht op de bestelling gecontroleerd en de rest in zijn naam gedaan. Heeft de klant een kredietlimiet en zou deze bestelling erover gaan, dan wordt de bevestiging geweigerd met een bericht dat dat zegt. Dit is het scenario *One action, three domains* op de [startpagina](/#try).

**'s Middags: het magazijn.** Meld u aan als Will De Backer, de magazijnverantwoordelijke, en open [Inventory](/app/signin?as=will&next=/app/inventory). Het scherm toont de ontvangsten, leveringen en interne transfers die nog te verwerken zijn, met de late aangeduid, en de voorraad per product en magazijn met wat tekort, op of laag is. Open de levering die Sams bevestiging heeft aangemaakt: een scanvak bovenaan werkt met een barcodescanner of de camera van de telefoon, elke scan zegt waar de lijn staat, en **Validate** verplaatst precies wat gescand is. Wat niet gescand is, gaat in backorder. De leveringsbon komt als pdf, met hoeveelheden en nooit een prijs.

**Herbevoorrading en aankoop.** Northwind houdt minimum- en maximumregels bij op zijn snellopers. In de demo zit één artikel onder zijn minimum, dus de herbevoorradingsrun heeft al een prijsaanvraag voor de leverancier klaargezet. Open [Purchase orders](/app/signin?as=will&next=/app/r/purchasing/purchase_orders) als Will om ze te zien. Een aankooporder bevestigen maakt de inkomende ontvangst aan; de ontvangst valideren zet de goederen in voorraad; **Create bill** maakt van wat ontvangen is de aankoopfactuur. Een bevestigde aankooporder houdt zijn lijnen, prijzen en hoeveelheden: om hem te wijzigen, annuleert u hem en bevestigt u een verbeterde, zodat wat de leverancier heeft toegezegd ook is wat het systeem toont.

**'s Namiddags: facturatie en de bank.** Meld u aan als Alex Dubois, de boekhouder, en open [Invoices](/app/signin?as=alex&next=/app/r/accounting/journal_entries). Een factuur die uit een bestelling komt, draagt alleen de productlijnen; de btw-lijnen, de vordering en de totalen zijn afgeleid, en boeken geeft haar haar nummer. Open daarna [Bank](/app/signin?as=alex&next=/app/bank). De lijnen van de rekeninguittreksels staan opgelijst, de nog af te punten eerst. Een lijn selecteren toont de voorgestelde overeenkomsten met een score en de redenen, zoals een gestructureerde mededeling die bij een factuur past of een bedrag dat gelijk is aan een openstaand saldo. **Auto-reconcile** boekt de zekere in één keer. Uittreksels komen binnen als camt.053-, CODA-, MT940-, OFX- of CSV-bestand, of via een bankkoppeling.

**Einde van de dag: de groep.** Meld u aan als Olivia Peeters, de beheerder, en wissel van vennootschap in de bovenbalk op het scherm met de [boekingen](/app/signin?as=admin&next=/app/r/accounting/journal_entries): België, Frankrijk, dan het Verenigd Koninkrijk in pond. Elke vennootschap heeft haar eigen rekeningstelsel, btw-tarieven en btw-regimes, en de pagina [Finance](/app/finance) consolideert de moeder met haar dochters. Open [My work](/app/signin?as=maria&next=/app/work) als Maria om de taak *Large order approval* te vinden die op haar wacht: bestellingen boven de 10.000 passeren langs een goedkeuringsstap voor ze verder gaan, en wie goedkeurt is nooit wie de bestelling heeft aangemaakt.

:::matrix Van offerte tot betaling op de demo: wie op de knop drukt, en wat de databank zelf doet
Stap | Verkoop (Sam, Maria) | Magazijn (Will) | Boekhouding (Alex) | Gedaan door de databank
De offerte en haar lijnen schrijven | yes | no | no | Prijzen, btw en totalen
De bestelling bevestigen | yes | no | no | Kredietcontrole, levering aangemaakt, voorraad gereserveerd
De levering picken, scannen en valideren | no | yes | no | Voorraad verplaatst, backorder voor de rest, geleverde hoeveelheden op de bestelling
De factuur aanmaken en boeken | no | no | yes | Btw- en vorderingslijnen, het factuurnummer
De betaling registreren of afpunten | no | no | yes | Voorstellen tot afpunten, de factuur als betaald gemarkeerd
Een bestelling boven de 10.000 goedkeuren | Maria | no | no | De taak in My work, nooit voor wie de bestelling schreef
:::

## Wat vandaag draait

Alles uit de dag hierboven zit in het product en is van begin tot eind getest: relaties en bedrijven, leads en een pipeline, offertes en bestellingen, facturatie uit bestellingen op bestelde of geleverde hoeveelheden, aankoop van prijsaanvraag tot aankoopfactuur, magazijnen, transfers, voorraadstanden, loten, herbevoorradingsregels, barcodes en bijkomende aankoopkosten. De boekhouding is dubbel, met wettelijke jaarrekeningen voor België, Frankrijk, het Verenigd Koninkrijk, Luxemburg en Nederland, btw-aangiften in het officiële formaat, aanmaningen in niveaus, SEPA-overschrijvingen en -domiciliëringen, e-factuurbestanden in Peppol BIS 3 en Factur-X, afpunten van de bank en bankkoppelingen via één PSD2-provider, vaste activa, budgetten en consolidatie. Meerdere vennootschappen, munten en landen zitten erin vanaf de eerste dag, zoals de drie vennootschappen van de demo tonen.

Twee dingen waar de zaakvoerder van een groothandel doorgaans naar vraagt, zitten er ook in. Een portaalklant, Margaret Holt van Globex, meldt zich aan en ziet [de bestellingen en facturen van haar bedrijf](/app/signin?as=globex&next=/app/r/sales/sales_orders) en niets van uw kosten of uw personeel. En een AI-agent die alleen mag lezen, Robo, leest elke bestelling en elke voorraadlijn van de drie vennootschappen en wordt bij elke wijziging geweigerd, door dezelfde regels die een mens weigeren. De volledige lijst van domeinen staat in [de bedrijfsdomeinen](/docs/modules) (in het Engels), en de gemeten cijfers op [waarom SORlean](/nl/why).

## Wat u zou toevoegen

De eerste iteraties van een verdeler gaan meestal over controle en over de partners rond het magazijn.

- **Een leverancier moet goedgekeurd zijn voor hij een aankooporder krijgt.** Een kleine tabel, één actie en één regel die de bevestiging weigert tot de aankoopdienst de leverancier heeft goedgekeurd: [het recept voor leveranciersgoedkeuring](/docs/recipes#create-a-supplier-approval-process).
- **Aankooporders boven een bedrag hebben een tweede handtekening nodig.** Ofwel een workflow met een goedkeuringsstap, zonder nieuwe tabel, ofwel hetzelfde patroon als de verkoopgoedkeuring die de demo al draait: [aankooporders goedkeuren boven een drempel](/docs/recipes#implement-purchase-order-authorisation-above-a-threshold).
- **Bevestigde bestellingen gaan naar de transporteur, en zijn bevestigingen komen terug.** Gebeurtenissen en ondertekende webhooks naar buiten, één actie naar binnen die een dubbel bericht veilig negeert: [een extern operationeel systeem koppelen](/docs/recipes#integrate-an-external-operational-system).
- **Eén klant krijgt zijn eigen prijzen met staffels.** Prijslijsten en prijsregels doen dit al zonder wijziging aan het schema: [een klantspecifieke prijsregel](/docs/recipes#add-a-customer-specific-pricing-rule). Wanneer Belgische B2B-e-facturen verzonden moeten worden in plaats van geëxporteerd, voegt de [Peppol-uitbreiding](/docs/ext-peppol) een gecertificeerd toegangspunt toe.

## De grenzen

Voor een groothandel tellen deze punten van de [pagina met beperkingen](/docs/limitations) het meest. Voorraad die als FIFO gewaardeerd is, wordt in werkelijkheid aan gemiddelde kostprijs gewaardeerd. Kits worden bij verkoop niet uitgesplitst, en een verkoop in dropshipping heeft geen eigen levering. Btw-aangiften, SEPA-bestanden en e-facturen worden aangemaakt zodat u ze zelf indient; het belastingportaal, uw bank of een Peppol-toegangspunt doet het verzenden. Er is geen intracommunautaire opgave, geen Belgische jaarlijkse klantenlisting en geen Intrastat. Bankkoppelingen gebruiken één provider en synchroniseren op vraag. Lokalisatie bestaat voor vijf landen, en een boekhouder hoort het pakket na te kijken voor u er wettelijke boeken op bijhoudt. De schermen bestaan en zijn getest, maar het product is het systeem eronder, en de meeste bedrijven krijgen schermen op maat van hun eigen magazijn en bureau.

## Wat het zou kosten

De software is gratis: geen gebruikerslicenties, geen abonnement, geen licentie, en ze wordt niet duurder wanneer u een tweede aankoper of een derde verkoper aanwerft. Waar u voor betaalt, is werk. Implementatie betekent uw vennootschappen, rekeningstelsels en btw, uw producten en prijslijsten, uw klanten en leveranciers, de schermen die uw magazijn en uw verkoopteam nodig hebben, en de koppelingen met uw bank en uw transporteurs, samen afgebakend en als project geprijsd. Iteraties zijn de regels waarvan u merkt dat u ze nodig hebt zodra het draait, klein en één voor één geprijsd. Onderhoud is hosting, upgrades, back-ups en iemand om te bellen.

De implementatiepartner, ADSYME, verbindt zich ertoe dat het jaartotaal van implementatie, iteraties en onderhoud nooit boven de volledige loonkost van een junior medewerker komt, met ondersteuning van seniorniveau. De [kostenpagina](/nl/cost) heeft een uitgewerkt voorbeeld voor vijfentwintig mensen over vijf jaar en een vergelijker die u met uw eigen cijfers invult. Dertig minuten met de implementatiepartner via [/nl/contact](/nl/contact) volstaan om een eerste afbakening te schetsen.

:::faq
### We hebben twee magazijnen en een toonbank. Past dat?
Ja. Magazijnen, locaties, interne transfers ertussen en bevoorradingsroutes horen bij de voorraad, en de kassa verkoopt uit een eigen magazijn. Voorraad verandert alleen via een voorraadbeweging, dus de hoeveelheid die u op de ene plaats ziet, is dezelfde die de boeken en het andere magazijn zien.

### Onze dochters gebruiken een ander rekeningstelsel. Is dat een probleem?
Nee, zo werkt de demo. Elke vennootschap heeft haar eigen rekeningstelsel, btw-codes en btw-regimes uit het lokalisatiepakket van haar land, en de pagina Finance consolideert de groep. Vandaag bestaan vijf pakketten: België, Frankrijk, het Verenigd Koninkrijk, Luxemburg en Nederland.

### Kunnen onze klanten hun bestellingen zien zonder ons te bellen?
Ja. Een portaalklant meldt zich aan en ziet zijn eigen offertes, bestellingen en facturen, en downloadt de pdf's. Kostprijzen, marges en de namen van uw personeel zijn niet aan zijn rol toegekend, dus geen enkel scherm en geen enkele vraag kan ze tonen.

### Wat gebeurt er met een bestelling die per vergissing bevestigd is?
Een bevestigde bestelling kan niet bewerkt worden, omdat ze is wat de klant heeft toegezegd. U annuleert ze, wat de gereserveerde voorraad vrijgeeft, en bevestigt een verbeterde. Elke stap staat in de geschiedenis van het record, met wie wat deed en wanneer.
:::
