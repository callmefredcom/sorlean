# AI in een ERP: lezen, wijzigen, nooit aanraken

Een ERP met AI is een bedrijfssysteem waarin een taalmodel vragen over het bedrijf in gewone taal beantwoordt, AI-dashboards en rapporten bouwt, facturen inleest als ontwerp en agents laat werken. Dat is nuttig als de AI leest met dezelfde rechten als de mensen en niets wijzigt wat een mens niet heeft goedgekeurd. Deze gids is voor de zaakvoerder of financieel verantwoordelijke van een bedrijf van 20 tot 50 mensen die over "AI ERP" hoort en wil weten wat echt is, wat riskant is en wat u moet vragen.

## AI ERP of ERP met AI?

Leveranciers gebruiken beide termen. Een "AI ERP" zet de assistent vooraan, een "ERP met AI" voegt AI-functies toe aan bestaande software. Belangrijker dan het label is één vraag: **waar staan de regels?** Staan ze in de instructies aan de AI, dan gelden ze zolang de AI ze volgt. Staan ze in de database waarlangs de AI moet passeren, dan gelden ze voor elke persoon, elk scherm en elke agent, altijd.

## Waar AI in een ERP vandaag helpt

- **Rapportage uit het ERP.** "Omzet per maand dit jaar", "Welke klanten zijn ons het meest verschuldigd?": het antwoord komt in seconden uit de actuele gegevens, waar vroeger een export, een rekenblad en een namiddag nodig waren.
- **AI-dashboards.** De antwoorden die u elke maandag wilt, worden kaarten op een dashboard dat zichzelf bijwerkt, met filters voor periode, klant of magazijn.
- **Automatische rapporten en waarschuwingen.** Hetzelfde dashboard elke week in de mailbox van elke verantwoordelijke, en een bericht in het boekhoudkanaal wanneer de achterstallige facturen een drempel overschrijden.
- **AI-data-analyse in gewone taal.** Vervolgvragen zoals "en vorig jaar?" werken gewoon.
- **Documenten inlezen.** Een leveranciersfactuur of kasticket wordt een ontwerp dat iemand controleert.

## Waar u op let bij een AI-rapportagetool

1. **U ziet de query.** Een antwoord is leesbare SQL, geen getal dat u moet geloven.
2. **Hij draait met de rechten van wie de vraag stelt,** afgedwongen door de database en niet door een instructie aan het model.
3. **Iemand kan een antwoord één keer valideren,** waarna het het officiële cijfer is en als voorbeeld dient.
4. **Woorden betekenen voor iedereen hetzelfde.** "Omzet" wordt één keer gedefinieerd en de AI past de definitie toe.
5. **Geplande rapporten respecteren de ontvanger.** Elke verkoper krijgt zijn eigen rijen, niet die van wie het rapport plande.
6. **Niets wordt gekopieerd.** De tool leest het systeem waar het staat.

[Insights](/docs/insights) in SORlean steunt op die zes punten: elke vraag wordt een alleen-lezen query met de beveiliging op rijniveau van wie vraagt, gevalideerd door wie het domein ontwerpt, vastgezet op dashboards en verstuurd per e-mail, Slack, Discord of als taak, telkens met de rechten van de ontvanger.

## Copiloten en agents

Een copiloot helpt een persoon die de controle houdt: antwoorden, ontwerpen, voorstellen. Een agent handelt zelf binnen grenzen. De handelingen die het bedrijf binden (goedkeuren, betalen, boeken, tekenen) horen bij een genoemde persoon, en het systeem moet dat afdwingen in plaats van te hopen dat de AI het onthoudt.

## De risico's

- **Rommelige stamgegevens** geven zelfzekere maar foute antwoorden. Het eerste AI-project is propere data.
- **Verzonnen cijfers.** De remedie: laat een query schrijven die op uw gegevens draait, en toon die.
- **De impact van schrijfrechten.** Een agent die mag schrijven, doet duizend wijzigingen terwijl een mens er één doet: smalle rechten, ontwerpen, menselijke goedkeuring en een audittrail.
- **Gegevens die buiten gaan.** Elke tool die ERP-gegevens kopieert, is een plek meer om te beveiligen.

## Wat SORlean doet

SORlean is een open-source system of record waarvan de regels in PostgreSQL staan. De [assistent](/docs/assistant) schrijft één alleen-lezen `SELECT`, uitgevoerd met uw rechten, en toont de SQL. [Insights](/docs/insights) bewaart vragen, laat ze valideren, bundelt ze in AI-dashboards met filters, verstuurt ze volgens een schema en bewaakt cijfers. Een dashboard kan [ingebed worden in een klantenportaal](/docs/insights-embed), alleen-lezen, met de klant vergrendeld door de database. Agents verbinden via de [MCP-server](/docs/mcp) met een beperkte sleutel en een verantwoordelijke persoon. Geen licentie per gebruiker, en niets wordt gekopieerd.

:::faq
### Hoe gebruikt u AI in een ERP?

Om vragen over het bedrijf in gewone taal te stellen, er dashboards en automatische rapporten van te maken, waarschuwingen te krijgen, facturen in te lezen als ontwerp en routinewerk te geven aan agents met beperkte rechten. Goedkeuren, betalen, boeken en tekenen blijven mensenwerk.

### Werkt ChatGPT met een ERP?

Ja, via een koppeling die het een sleutel met beperkte rechten geeft. SORlean levert een MCP-server waarmee ChatGPT, Claude en andere verbinden; elke vraag wordt een alleen-lezen query met de rechten van die sleutel.

### Gaat AI het ERP vervangen?

Nee. AI verandert hoe mensen het ERP gebruiken en automatiseert werk eromheen, maar het register van het bedrijf en de regels blijven nodig. AI heeft ze net meer nodig.

### Is het veilig om AI onze cijfers te laten lezen?

Ja, als de queries draaien met de rechten van wie vraagt, alleen-lezen, in de database, en het model alleen het resultaat krijgt dat het samenvat. Vraag om de query te zien en vergelijk de antwoorden van twee gebruikers.

### Wat kost AI in SORlean?

De software is gratis; de AI kost alleen de aanroepen van het model, één voor één getoond. Rapporten, dashboards, verzendingen en waarschuwingen voeren SQL uit, niet het model.
:::

## Bronnen

- SORlean, [AI-dashboards en automatische rapporten](/docs/insights) (in het Engels), december 2026
- SORlean, [AI in ERP](/guides/ai-in-erp), de Engelse versie van deze gids

Een fout gezien? Laat het ons weten op de [contactpagina](/nl/contact) en we passen de pagina en haar datum aan.
