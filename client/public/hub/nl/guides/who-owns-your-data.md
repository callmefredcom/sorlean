# Wie uw bedrijfsgegevens bezit, en wat er gebeurt als u vertrekt

Elke leverancier zal u zeggen dat uw gegevens van u zijn. Weinigen zeggen u wat dat betekent op de dag dat u stopt met betalen. Deze gids loopt door het vertrek uit drie soorten systemen, legt het verschil uit tussen een "export" en een kopie van de databank, geeft u de vijf vragen die u aan elke leverancier stelt voor u tekent, en zegt hoe SORlean op elk ervan antwoordt. Lees ze voor u een systeem kiest, niet erna.

## De vraag die niemand stelt op de demo

Een bedrijf van 20 tot 50 mensen verandert misschien twee keer in twintig jaar van bedrijfssysteem. Elke verandering gebeurt onder druk: een leverancier heeft zijn prijzen verhoogd, een product is stopgezet, een implementatiepartner laat niets meer van zich horen, het bedrijf is overgenomen of heeft zelf iemand overgenomen. Op dat moment is de vraag niet "wat doet het nieuwe systeem?" maar "wat kunnen we meenemen?"

Het antwoord hangt af van een beslissing die jaren eerder genomen is, op de demo, toen niemand ze stelde. Wie bezit de gegevens, in welke vorm, met wat eraan vast, en wat is er nodig om ze ergens anders te laten draaien?

## Drie vertrekken

**Een gehost pakket verlaten.** U betaalt per gebruiker voor een product dat de leverancier draait. Als u vertrekt, geeft het contract u een periode om te exporteren. De export is een reeks bestanden, meestal één per soort record: klanten, producten, bestellingen, facturen. De schermen, de rapporten, de workflows en de regels waaraan u twee jaar geconfigureerd hebt, zijn van de leverancier en blijven achter. De geschiedenis van wie wat gewijzigd heeft, is soms exporteerbaar, vaak niet. Na die periode wordt uw account verwijderd, en de enige kopie van de laatste tien jaar van uw bedrijf zijn de bestanden op een laptop.

**Een online boekhoudpakket verlaten.** De boeken zijn de meest gereglementeerde gegevens die het bedrijf heeft en de gegevens die jaren later het vaakst gecontroleerd worden. De export geeft u het grootboek als lijnen en de facturen als pdf's. De verbanden ertussen, welke betaling welke factuur vereffend heeft, welke banklijn met wat afgepunt is, gaan vaak verloren of worden herleid tot een referentienummer. De regels van het pakket over wat wanneer gewijzigd mocht worden, zijn weg. Het nieuwe pakket importeert openingsbalansen en begint opnieuw; het detail van de vorige jaren leeft in de bestanden, leesbaar zolang het formaat dat is.

**Een zelf gedraaid systeem verlaten.** U bezit de databank. Het vertrek is een kopie ervan, genomen met één opdracht, en de enige vraag is of een ander systeem of een andere implementatiepartner ze kan lezen. Is het systeem open source, in een standaarddatabank, met de regels geschreven waar een lezer ze kan zien, dan is het antwoord ja, en is het vertrek een overdracht. Is het systeem maatwerkcode die één ontwikkelaar geschreven heeft, dan is de databank van u, maar het begrip ervan misschien niet.

## Wat een "export" u geeft, en wat een databankkopie u geeft

Die twee woorden worden gebruikt alsof ze hetzelfde betekenen. Dat doen ze niet.

Een **export** is een reeks tabellen als rekenbladen of tekstbestanden. U krijgt de rijen. U verliest meestal vier dingen.

- **De verbanden.** Een factuurlijn verwees naar een product, een klant en een bestelling. In de export draagt ze hun namen of codes, en het nieuwe systeem moet ze opnieuw aan elkaar koppelen, wat misloopt bij elk hernoemd product en elke dubbele klant.
- **De geschiedenis.** Wie de prijs veranderd heeft, wanneer, van wat. De meeste exports geven het record zoals het nu is, niet hoe het zo geworden is.
- **De regels.** Een geboekte factuur kon niet gewijzigd worden; een verkoper zag alleen zijn eigen bestellingen; een bestelling boven de kredietlimiet had goedkeuring nodig. Niets daarvan zit in een bestand met rijen. Het nieuwe systeem heeft zijn eigen regels, of geen.
- **De context.** Notities, bijlagen, goedkeuringen, de e-mail die bij de offerte zat. Sommige exports bevatten ze; veel niet.

Een **databankkopie** is het geheel: elke tabel, elk verband ertussen zoals de databank het bijhield, elke regel als leesbare functie of beperking, elke lijn geschiedenis in het auditspoor, elke verwijzing naar een bijlage. Zet ze terug op een andere server en het bedrijf staat er, met zijn regels, precies zoals het was. Dat verschil is geen technisch detail. Het bepaalt of u over vijf jaar kunt bewijzen wat er gebeurd is en kunt blijven werken terwijl u beslist wat u verder doet.

:::matrix Wat u hebt de dag na uw vertrek, per soort systeem
Wat u behoudt | Gehost pakket | Online boekhoudpakket | Zelf gedraaid, gesloten code | SORlean
De records, als rijen | yes | yes | yes | yes
De verbanden tussen records, intact | partial | partial | yes | yes
De geschiedenis van elke wijziging | partial | no | partial | yes
De bedrijfsregels, leesbaar | no | no | partial | yes
De software, om ermee verder te draaien | no | no | partial | yes
Tijd om elders te draaien | maanden | maanden | hangt af van de ontwikkelaar | uren voor de gegevens, een overdracht voor de rest
:::

De tabel gaat over soorten systemen, niet over producten met naam; een bepaalde leverancier kan het beter of slechter doen dan zijn kolom. Net daarom zijn de vragen hieronder de moeite waard.

## Vijf vragen voor elke leverancier

Stel ze op de demo, schriftelijk, en bewaar de antwoorden.

1. **In welk formaat krijgen we onze gegevens als we vertrekken?** Bestanden per tabel, of een volledige kopie van de databank? Als het bestanden zijn, in welk formaat, en zit elke tabel erin, ook instellingen, notities en bijlagen?
2. **Overleven de verbanden tussen records?** Verwijst een factuurlijn nog naar haar product en bestelling, met een sleutel die zal matchen, of alleen met een naam?
3. **Krijgen we de geschiedenis?** Elke wijziging aan elk record, met wie en wanneer, of alleen de huidige toestand?
4. **Krijgen we de regels?** De rechten, de goedkeuringsdrempels, de statussen die een document doorloopt: kunnen we ze lezen, en zou een ander systeem ze kunnen afdwingen?
5. **Hoe lang duurt het voor we ergens anders draaien?** Met wat, gedraaid door wie, en wat betalen we u tijdens de overgang?

Een leverancier die alle vijf eerlijk beantwoordt, is er een die u kunt verlaten, en dat is de beste reden om te blijven.

## Hoe SORlean op elk ervan antwoordt

**Formaat.** Uw gegevens staan in een standaard PostgreSQL-databank die u of uw implementatiepartner draait op hosting die u beheert. Een kopie is één opdracht, en het resultaat kan teruggezet worden op elke PostgreSQL-server. Er is geen exportstap omdat er niets is om uit te exporteren: de databank is het bedrijf.

**Verbanden.** Elke verwijzing tussen records is een echte databankverwijzing, bewaakt door de databank, en ze komt mee met de kopie. Een factuurlijn in de kopie verwijst naar hetzelfde product, dezelfde klant en dezelfde bestelling als voordien.

**Geschiedenis.** Elke wijziging aan een gecontroleerd record wordt weggeschreven in een logboek waaraan alleen toegevoegd kan worden: wie welk veld gewijzigd heeft, van wat naar wat, wanneer, en, als een AI-agent het deed, welke agent, welke sleutel en welke persoon ervoor verantwoordelijk was. Het logboek is een tabel in dezelfde databank en komt mee met de kopie. Wijzig in de demo het e-mailadres van een contact als [Maria](/app/signin?as=maria&tour=history&next=/app/r/core/parties) en open het tabblad Geschiedenis om één regel te zien verschijnen.

**Regels.** De regels staan in de databank als leesbare functies en beperkingen, met bij elke tabel en elke kolom een commentaar die zegt waarvoor ze dient. Een andere implementatiepartner opent het schema en leest wat het bedrijf afdwingt. De [schemareferentie](/docs/schema) (in het Engels) wordt gegenereerd uit de live databank en toont hetzelfde in een browser.

**Software.** SORlean is open source onder de MIT-licentie. Die licentie laat u ze gebruiken, wijzigen en houden zonder toestemming van wie dan ook. Er is geen eigen runtime: ze heeft PostgreSQL en een Python-proces nodig, allebei vrij beschikbaar. Zou het project morgen stoppen, dan blijft uw kopie draaien en kan elke implementatiepartner ze onderhouden.

**Tijd.** Uren voor de gegevens, omdat de kopie de gegevens is. Een overdracht voor de rest: een nieuwe implementatiepartner leest het schema, de documentatie die bij de repository zit en de instructies die voor codeeragenten geschreven zijn, en neemt over zonder migratie.

## Het auditspoor als bewijs

Eén gevolg verdient zijn eigen alinea. Omdat de geschiedenis mee komt met de kopie, en omdat ze elke wijziging aan de records die ertoe doen vastlegt met wie, wanneer en van wat, is de databank ook het bewijs. Een revisor die vraagt waarom een factuur dat bedrag heeft, ziet wie het ingesteld heeft. Een betwisting met een klant over een geleverde hoeveelheid wordt beslecht vanuit de registratie van de voorraadbeweging. Een vraag of een mens dan wel een agent een boeking gedaan heeft, wordt beantwoord vanuit de boeking zelf. Geheimen komen nooit in het logboek, en klanten zien die kolommen nooit. De [waarom-pagina](/nl/why) noemt dit bij de vijf beweringen die u in de demo kunt nagaan.

## Wat dit niet dekt

De databank bezitten betekent ze draaien, of ze door uw implementatiepartner laten draaien; SORlean is geen gehoste dienst. Een kopie is maar zo goed als de back-uproutine erachter, en die hoort bij het onderhoud dat uw implementatiepartner levert. Bijlagen die in een externe bestandsopslag staan, komen mee met hun verwijzingen, en de bestanden zelf volgen uw afspraak met die opslag. Wettelijke bestanden, btw-aangiften, SEPA-betalingen en e-facturen, worden aangemaakt als bestanden die u zelf verstuurt en worden bewaard als bijlagen; het verzendbewijs zit bij wie ze verzonden heeft. Lokalisatie bestaat voor vijf landen. De volledige lijst staat op de [pagina met beperkingen](/docs/limitations).

:::faq
### Als de gegevens hoe dan ook van ons zijn, waarom telt de softwarelicentie dan?
Omdat gegevens zonder de software die ze begrijpt een hoop tabellen zijn. Een MIT-licentie betekent dat u de software die uw gegevens leest zo lang mag blijven draaien als u wilt, ze mag wijzigen en aan een andere implementatiepartner mag doorgeven, zonder iemand iets te vragen. Een eigen licentie eindigt met het contract, en daarmee de mogelijkheid om uw eigen records te openen in het systeem dat ze gemaakt heeft.

### Wij zijn niet technisch. Wie neemt de kopie?
Uw implementatiepartner, als deel van het onderhoud, en een back-up is dezelfde handeling, elke nacht. Vraag om er één keer per jaar een teruggezet te zien op een testserver, en om uw eigen bedrijf erin getoond te krijgen. Die oefening van tien minuten is het bewijs dat het vertrek werkt.

### Bezit de hostingprovider iets?
Nee. De databank draait op een account op uw naam, bij een provider die u kiest. De provider bewaart de bytes en rekent de server aan; hij heeft geen rechten op de gegevens en geen aandeel in de software. Naar een andere provider verhuizen is een kopie en een terugzetting.

### Wat gebeurt er met de geschiedenis als we van implementatiepartner veranderen?
Niets. De geschiedenis zijn rijen in uw databank, en de nieuwe implementatiepartner erft ze samen met al de rest. De overdracht is een kwestie van het schema en de documentatie lezen, die allebei bij de software zitten, niet van iets migreren.
:::
