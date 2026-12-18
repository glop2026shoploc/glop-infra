# Architecture du code

## Note sur l'utilisation de l'IA

Pour plus de simplicité, les schémas présents sur ce document ont été générés, le texte a été corrigé avec l'IA, sauf les parties suivantes qu'elle a rédigées nous permettant notamment de voir les différents écarts à notre architecture : 
- [Où en est chaque service](#où-en-est-chaque-service)
- [État actuel et limites connues](#état-actuel-et-limites-connues)

## Back


### Choix techniques - Organisation en in, domain et out


#### Description 

Pour ce projet, nous avons décidé de choisir une architecture hexagonale à appliquer pour chaque micro-service. Chaque service a donc trois packages sous `com.glop.<service>`.

Chacun des packages a sa propre arborescence et son propre nommage, payload pour le package in contre entity pour le package out. Par contre, le nommage peut changer selon les cas. Par exemple, un package out qui appelle une API n'a pas d'entity, il utilise des payloads comme le package in.

#### Package in 

L'objectif de ce package est qu'il va contenir toutes les entrées du service. Dans la plupart des cas, ces entrées sont de type rest.
Le package est composé des sous-packages suivants : 

- Controller : Contient les classes servant à recevoir la requête.
- Mapper : Contient toutes les classes permettant de passer d'un format d'objet à un autre.
- Payload : Contient les formats attendus en entrée et sortie du micro-service.
- exception : Contient une classe permettant de gérer les exceptions remontées par le domaine métier et de renvoyer une réponse adaptée à la requête.

```mermaid
sequenceDiagram
    participant C as Client HTTP
    participant Ctrl as Controller
    participant M as Mapper
    participant H as Exception
    participant P as port.in

    C->>Ctrl: requête + Payload JSON
    Ctrl->>M: Payload requête vers Model
    M-->>Ctrl: Model
    Ctrl->>P: appel avec le Model
    alt succès
        P-->>Ctrl: Model
        Ctrl->>M: Model vers Payload réponse
        M-->>Ctrl: Payload réponse
        Ctrl-->>C: code HTTP + Payload JSON
    else exception métier remontée
        P--xH: exception métier
        H-->>C: code HTTP adapté + message
    end

```

#### Package out

L'objectif de ce package est qu'il va contenir tous les accès extérieurs du service. Dans la plupart des cas, ces sorties sont liées à une base de données ou à une API ou à un Topic RabbitMq. Dans certains cas, ce package n'est pas connecté à une ressource externe mais contient simplement une implémentation d'une solution (Exemple : la génération de Qrcode dans le micro-service commande. Au lieu d'une base de données, une liste aurait pu être utilisée, par exemple, si la persistance n'était pas requise). 

Le package est composé des sous-packages suivants : 

- Adapter : Classe servant à implémenter le contrat d'interface défini dans le domaine, elle sert de pont entre la partie métier du domaine et la partie technique du repository.
- Repository : Classe permettant d'interroger l'extérieur (bdd, api…).
- Mapper : Contient les classes permettant de passer du format des données externes au format du domaine.
- Exception : (Pas encore exploité en réalité, mais l'idée a été évoquée lors du rendu technique de GLOP) devrait contenir une classe permettant de convertir une erreur liée à une ressource (erreurs d'insertion en bdd, api externe non disponible) en erreur métier du domaine.



```mermaid
sequenceDiagram
    participant PO as port.out
    participant A as Adapter
    participant M as Mapper
    participant R as Repository
    participant E as Exception
    participant X as BDD / API / Topic

    PO->>A: appel avec un Model
    A->>M: Model vers format externe
    M-->>A: Entity / DTO
    A->>R: save / find / appel API / publication
    R->>X: SQL / HTTP / message
    alt succès
        X-->>R: résultat
        R-->>A: Entity / DTO
        A->>M: format externe vers Model
        M-->>A: Model
        A-->>PO: Model
    else erreur technique (prévu)
        X--xR: erreur BDD / API indisponible
        R--xE: exception technique
        E--xPO: exception métier
    end

```

#### Package domain

L'objectif de ce package est de contenir la logique métier. Ce métier se charge d'orchestrer les appels à des ports de sortie pour répondre à une requête, il n'a pas la connaissance de la stack technique et remplacer un adapter par un autre implémentant la même interface ne doit pas l'impacter. (Exemple : si la base de données passait de postgres à du sql-server et que JPA était remplacé par Jooq, cela serait transparent pour le service). 

Le package est composé des sous-packages suivants : 

- Service : Contient toute la logique métier, sert d'orchestrateur en appelant différents port out si besoin pour traiter une requête. 
- Port
    - in : Contient tous les contrats d'interface que le domaine propose qui sont implémentés par les services.
    - out : Contient tous les contrats d'interface interagissant avec l'extérieur dont les services vont avoir besoin. 
- Model : Contient toutes les classes métier avec lesquelles le service interagit.
- Exception : Contient toutes les exceptions métier renvoyées. 


```mermaid
sequenceDiagram
    participant PI as port.in
    participant S as Service
    participant PO as port.out

    PI->>S: appel avec un Model
    S->>S: règles métier sur le Model
    S->>PO: appel avec un Model
    PO-->>S: Model
    Note over S,PO: le Service peut appeler<br/>plusieurs ports de sortie
    alt règle métier non respectée
        S--xPI: exception métier
    else succès
        S-->>PI: Model
    end

```
#### Package config

Ce package regroupe la configuration du micro-service, en particulier la sécurité et la documentation de l'API.

##### Sécurité (config.security)

- Génération du token JWT d'un utilisateur après authentification (JwtUtils, qui implémente le port de sortie TokenPortOut utilisé par AuthService).
- Filtre appliqué à chaque requête HTTP (JwtFilter) : il valide le token et authentifie l'utilisateur auprès de Spring Security. Les règles d'accès aux routes sont définies dans SecurityConfig.
- Génération d'un token au nom du service (generateServiceToken), utilisé pour appeler les autres micro-services, par exemple le catalogue.

##### Documentation (OpenApiConfig)

- Configure OpenAPI pour indiquer les appels qui exigent une authentification. L'interface Swagger affiche alors un bouton "Authorize" pour saisir un token JWT.


#### Vision globale : 

Plus globalement, les packages traitent une requête de la façon suivante : 

1. In : La requête arrive et est transmise au domain par un port in.
2. Domain : La requête est traitée par le service implémentant le port in. Le service appelle différents ports out.
3. Out : L'adapter implémentant le port out reçoit la demande et appelle le/les repositories pour traiter la demande et renvoie un retour.
4. Le service renvoie la réponse du port out.
5. Le controller reçoit, convertit et renvoie la réponse du port in au client.


#### Diagramme de package 


```mermaid
classDiagram
    direction TB
    namespace in_restapi {
        class controller
        class inMapper["mapper"]
        class payload
        class handler["GlobalExceptionHandler"]
    }
    namespace domain {
        class portIn["port.in"]
        class service
        class model
        class portOut["port.out"]
        class exception
    }
    namespace out {
        class adapter
        class outMapper["mapper"]
        class repository
        class entity
    }

    controller ..> portIn
    controller ..> inMapper
    inMapper ..> payload
    inMapper ..> model
    handler ..> exception
    portIn <|.. service
    service ..> model
    service ..> portOut
    service ..> exception
    portOut <|.. adapter
    adapter ..> outMapper
    adapter ..> repository
    model <.. outMapper
    outMapper ..> entity
    repository ..> entity
```


#### Justification

L'objectif de ce découpage est de permettre le plus de flexibilité possible. Nous voulions pouvoir réutiliser des développements et facilement pouvoir faire évoluer nos connecteurs. Chaque package a sa propre responsabilité.
Le but, c'est que `domain` ne dépende pas du reste, il se charge de la logique métier mais pas de comment elle est exécutée. Le service appelle des interfaces (les ports), et c'est Spring qui lui donne le bon adapter au démarrage. Le schéma montre les packages et qui utilise qui.
L'avantage, c'est que cela permet de facilement changer une implémentation. Par exemple, si un micro-service ou une base de données change, le service n'est pas impacté directement ; dans le cas du Qrcode, changer de librairie de génération n'impactera pas le service. Aussi, cela permet de brancher n'importe quelle entrée, une méthode du service est aussi bien compatible avec un rest controller qu'avec un topic rabbitmq.

#### Conséquences 

Du coup, un objet commande, par exemple, existe en trois classes (`OrderPayload`, `OrderModel` et `OrderEntity`), et on passe de l'une à l'autre avec des mappers. Pour cela, on utilise la dépendance `MapStruct` permettant de définir des mappings sans avoir à tout développer et en évitant les contrôles de non-nullité. 

À côté des trois packages, users, catalogue et commande ont aussi un package `config` pour la sécurité JWT. Dans fidelity, ces classes sont dans `in.restapi.config`.


#### Un exemple dans commande

Quand un client paie son panier (`POST /api/commande/cart/checkout`), `CartController` appelle `CartPortIn`, qui est implémenté par `CartService`. Le service relit les prix dans catalogue avec `CatalogueProductPort`, enregistre le panier avec `CartPortOut`, puis débite le portefeuille ou les points.

`CartService` passe par `LoyaltyPortOut` pour parler à fidelity, il ne sait pas que c'est du REST derrière. Comme les points doivent passer en asynchrone plus tard, normalement il suffira de changer l'adapter. C'est aussi `LoyaltyAdapterOut` qui récupère les erreurs HTTP de fidelity et les remplace par une `CartException`, l'exception du domaine.

Pour les tests, `CartServiceTest` remplace les ports par des mocks Mockito. On peut donc tester le paiement sans base et sans lancer catalogue ni fidelity.


#### Autres options envisagées

##### Architecture Hexagonale X Projets Maven
Au départ, nous pensions appliquer l'architecture hexagonale de façon plus restrictive en utilisant les projets maven. L'objectif était de s'assurer que le package in n'ait que les dépendances dont il a besoin. Nous avons décidé de ne pas appliquer cette idée finalement car elle était trop longue à implémenter pour chaque micro-service. Travaillant en parallèle sur différents micro-services, il fallait pouvoir assez vite développer la base des micro-services sur lesquels nous devions travailler, c'est pour cela que nous avons décidé d'appliquer l'architecture hexagonale mais sans le découpage en projets maven.


##### Découpage en couches simples sans ports

Une autre option envisagée était les couches classiques, où le service utilise directement les repositories JPA et les clients HTTP.

| | Couches classiques | Hexagonale |
|---|---|---|
| Le service dépend de | JPA, `RestClient` | ses ports seulement |
| Passer un appel de REST à RabbitMQ | on modifie le service | on change l'adapter |
| Tester le service | il faut mocker des classes JPA ou HTTP | on mocke les ports |
| Nombre de classes | moins | une dizaine pour une simple lecture en base |

Au moment du R2, on savait déjà que certains échanges allaient changer. Les points de fidélité et les notifications doivent passer par RabbitMQ, et on simule d'abord les partenaires (banque, mairie, notifications). Avec des ports, ces changements devraient rester dans `out`. On le voit déjà dans catalogue, où les notifications passent par `NotificationPortOut`. Pour l'instant, l'adapter `MockNotificationAdapterOut` écrit le message dans les logs. Avoir la même structure dans tous les dépôts aide aussi quand on doit lire le service de quelqu'un d'autre.

Par contre, ça fait beaucoup de fichiers. Pour lire une table et renvoyer le résultat, on écrit un controller, un payload, deux mappers, deux ports, un service, un model, un adapter, une entity et un repository. Il reste aussi quelques limites, qu'on liste plus bas.

### Où en est chaque service

users, catalogue, commande et fidelity suivent cette organisation. Les packages sous `in` et `out` changent selon ce que le service utilise.

| Service | `in` | `out` |
|---|---|---|
| users | `restapi` | `jpadata` (sa base), `catalogue` (créer et lire les commerces), `randomuser` (avatars) |
| catalogue | `restapi`, `startup` (envoie les photos dans Garage au démarrage), `rabbitmq` (POC) | `postgresdb`, `garage` (photos), `notification` (simulées), `rabbitmq` (POC) |
| commande | `restapi` | `postgresdb`, `catalogue` (produits et prix), `fidelity` (points) |
| fidelity | `restapi` | `postgresdb` |

statistiques n'a encore que sa classe de démarrage. gateway et eureka-server n'ont pas de couches, vu qu'ils ne contiennent pas de métier (les routes de la gateway sont dans son `application.yaml`).

Pour les tests qui ont besoin d'une base, catalogue et commande utilisent Testcontainers avec un vrai PostgreSQL, users et fidelity utilisent H2. Dans users et fidelity, les tests d'adapters se font surtout avec des mocks.

### État actuel et limites connues

On a relu les imports des packages `domain` sur `dev`. La plupart du code suit l'organisation, mais le domaine utilise encore du code technique à quelques endroits.

- Dans catalogue (`ProductService`, `ShopService`) et commande (`OrderService`, `WalletService`), le domaine lance des `ResponseStatusException`, et `CartException` garde un `HttpStatus`. Ces classes viennent de Spring Web, donc c'est le service qui choisit le code HTTP, alors que normalement c'est le rôle de `in`. fidelity et users utilisent déjà des exceptions métier, transformées en code HTTP par un handler dans `in.restapi`, et catalogue a commencé avec `ShopNotFoundException`. On pourra faire pareil pour le reste.
- Dans catalogue, le port `TestMessageAdapterOut` importe `QueueMessageSend`, un payload de `in`. L'import n'est pas utilisé, mais il suffit pour que le domaine dépende de `in`. C'est le code de test du POC RabbitMQ, pas un vrai flux.
- Dans users, `AuthService` et `AccountService` utilisent le `PasswordEncoder` de Spring Security, donc le domaine dépend de Spring Security. Pour les tokens, `AuthService` passe bien par un port (`TokenPortOut`).
- `TokenPortOut` est implémenté par `JwtUtils`, qui est rangé dans `config.security` alors que les autres adapters de users sont dans `out`.
- Les services ont `@Service`, la plupart ont aussi `@Transactional`, et la plupart des models utilisent Lombok. Ça, on le garde exprès, enlever Spring du domaine demanderait beaucoup de config pour pas grand-chose sur ce projet.
- Les noms ne sont pas les mêmes partout, `jpadata` dans users et `postgresdb` ailleurs, et les exceptions ne sont pas rangées au même endroit selon le service.


Pour corriger les différents problèmes remontés ci-dessus, nous allons tout d'abord passer par une correction de ces écarts, et faire plus attention lors des prochaines revues de code. Ce document servira aussi de référence pour les prochains développements des micro-services.
La mise en place de tests d'architecture pourrait aussi permettre de s'assurer que tout reste cohérent.

## Front

Le front Next.js suit le Feature-Sliced Design. Le code est rangé en couches `app`, `widgets`, `features`, `entities` et `shared`, et chaque couche utilise celles qui sont en dessous. Le schéma montre les couches, avec le paiement du panier comme exemple.

```mermaid
flowchart TD
    subgraph app
        panier["panier"]
    end
    subgraph widgets
        cartWidget["cart"]
    end
    subgraph features
        checkout["checkout-cart"]
    end
    subgraph entities
        cartEntity["cart"]
    end
    subgraph shared
        api["config, api"]
    end
    panier --> cartWidget
    cartWidget --> checkout
    cartWidget --> cartEntity
    checkout --> cartEntity
    cartEntity --> api
```

Par exemple, le widget `cart` affiche le panier et utilise la feature `checkout-cart` pour le formulaire de paiement. La server action de cette feature appelle `checkoutCart` dans `entities/cart`, qui fait l'appel à commande. On a relu les imports du front sur `dev`, et on n'a pas trouvé de fichier qui utilise une couche plus haute que la sienne, par exemple une entity qui importerait une feature. Les entities `client` et `shopkeeper` utilisent aussi `entities/user`, pour la session et le type `Credentials`.

On a pris le FSD plutôt que la structure par défaut de Next.js (tout dans `app` et un dossier `components`). La structure par défaut aurait été plus simple au début, mais avec le nombre de pages qu'on a, on aurait eu du mal à savoir où ranger un appel d'API ou un formulaire réutilisé. Avec le FSD, l'appel d'API va dans une entity, comme `checkoutCart`, et le formulaire dans une feature.