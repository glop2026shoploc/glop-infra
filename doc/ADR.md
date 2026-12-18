# Décisions d'architecture (ADR)

La plupart de nos choix sont déjà justifiés dans le R2 (dossier de choix techniques rendu en GLOP présent dans le dossier `/doc/annexes/`), avec les alternatives qu'on a regardées. On ne les réécrit pas ici. Ce fichier garde les décisions prises après le R2, pendant le développement du MVP, dont certaines changent ce que le R2 avait prévu.

## Décisions déjà justifiées ailleurs

| Décision | Où elle est justifiée |
|---|---|
| Microservices plutôt qu'un monolithe | R2, 1.2 |
| Architecture hexagonale (`in` / `domain` / `out`) | R2, 1.3, et CODE_ARCHITECTURE.md, partie "Pourquoi ce choix" (comparaison avec les couches classiques) |
| REST quand on attend la réponse, RabbitMQ sinon | R2, 1.4 (en pratique, voir ADR-4) |
| Une base PostgreSQL par service | R2, 1.5 et 2.3.3 |
| Next.js, shadcn/ui, Base UI | R2, 2.2 |
| Feature-Sliced Design dans le front | CODE_ARCHITECTURE.md, partie Front |
| Spring Boot, Spring Data JPA, Lombok, Springdoc, Maven | R2, 2.3 |
| Gateway, Eureka, fichiers de configuration, RestClient, RabbitMQ, Resilience4j, Spring Security | R2, 2.4 |
| Garage pour les images | R2, 2.5 |
| Docker, Docker Compose, OpenStack de la fac, GitHub Container Registry | R2, 2.6 |
| GitHub Actions | R2, 2.7 |
| Tests (JUnit 5, Testcontainers, Playwright, SonarQube) | R2, 2.8 |
| Observabilité (Prometheus, Loki, Tempo, Grafana) | R2, 2.9 |

## ADR-1 Les commerces passent de users à catalogue

### Contexte

Au départ, la fiche du commerce (adresse, catégorie, horaires) était stockée dans users, avec le compte du commerçant. En avançant sur le catalogue, on s'est rendu compte qu'il avait besoin du commerce à chaque lecture de produits. Les horaires et la validation par l'admin, c'est aussi de la logique liée à l'offre, pas au compte.

Pour nous, un commerce n'est pas la même chose dans les deux services. Dans users, c'est un compte commerçant qui se connecte. Dans catalogue, c'est une vitrine avec des produits et des horaires.

### Options envisagées

- Garder la fiche dans users, et faire appeler users par catalogue quand il en a besoin.
- Déplacer la fiche dans catalogue, et faire appeler catalogue par users quand un commerçant s'inscrit.

### Décision

La fiche du commerce est dans catalogue. users garde le compte du commerçant et appelle catalogue pour créer la fiche à l'inscription (`POST /shops`) et pour la relire (`GET /shops/{id}?requireValidation=false`). La migration `V0.0.5__move_shop_to_catalogue.sql` de users supprime les anciennes tables (`shop`, `opening_hours`, `category`, `address`).

### Justifications

Le catalogue lit les commerces beaucoup plus souvent que users. Avec la première option, chaque liste de produits aurait demandé un appel à users. Dans l'autre sens, users n'appelle catalogue qu'au moment de l'inscription et quand le commerçant affiche son commerce.

### Conséquences

L'inscription d'un commerçant dépend maintenant de catalogue. Si catalogue ne répond pas, users renvoie une erreur (`CatalogueException`). Au moment de l'inscription le commerçant n'a pas encore de token, donc users crée un token de service (rôle `SERVICE`, valable 60 secondes) pour appeler catalogue, et catalogue réserve `POST /shops` à ce rôle.

## ADR-2 Le porte-monnaie est dans commande, les points dans fidelity

### Contexte

Dans le R2 (1.2 et le MLD de la partie 1.5), le portefeuille du client était dans fidelity, avec les points, parce que les deux changent à chaque achat. Le paiement, lui, était déjà prévu dans commande. Quand on a écrit le schéma de la base de commande, il fallait décider où mettre l'argent.

### Options envisagées

- Laisser le porte-monnaie dans fidelity, comme dans le R2. commande appelle fidelity pour débiter l'argent à chaque paiement.
- Mettre le porte-monnaie dans commande et laisser les points dans fidelity.
- Une base partagée entre commande et fidelity. On l'a écartée parce qu'elle va contre la règle "une base par service" du R2.

### Décision

L'argent (tables `wallet` et `transaction`) est dans commande. Les points restent dans fidelity.

### Justifications

L'argent sert seulement à payer une commande. En le gardant dans commande, le débit du porte-monnaie et le passage de la commande à "payée" se font dans la même transaction locale, sans appel réseau au milieu. Les points, eux, ont leurs propres règles (gain, dépense, récompenses) et pourront venir d'autres sources que les commandes, donc ils restent dans fidelity.

### Conséquences

C'est un écart avec le R2, qu'on assume. Pendant un moment, fidelity avait encore une colonne `wallet_balance` dans `loyalty_account`, en double avec commande. Elle a été supprimée le 12/12 par la migration `V1.0.1__remove_duplicate_column_wallet_balance.sql`. Le paiement en points demande toujours un appel à fidelity.

## ADR-3 Les services lisent l'utilisateur dans le JWT, sans appeler users

### Contexte

Le R2 (2.4.7) a choisi Spring Security avec des JWT plutôt que Keycloak. users crée le token au login. Quand une requête arrive sur catalogue, commande ou fidelity, le service doit savoir qui la fait et avec quel rôle. Le R2 ne disait pas où le service va chercher ces informations.

### Options envisagées

- Lire l'utilisateur directement dans le token. users y met l'id de l'utilisateur, son rôle (`CLIENT`, `MERCHANT` ou `ADMIN`) et ce qui va avec, comme le `clientId` pour un client ou le `shopId` et l'`employeeRole` pour un commerçant. Chaque service vérifie la signature et lit ces champs, sans appel réseau. Par contre, le token reste valable jusqu'à son expiration, même si le rôle de l'utilisateur change entre-temps.
- Appeler users à chaque requête pour récupérer l'utilisateur et son rôle. Un rôle retiré ou un compte supprimé serait pris en compte tout de suite. Par contre, chaque requête sur un autre service demande un appel en plus, et si users tombe en panne, plus rien ne marche.

### Décision

Les services lisent l'utilisateur dans le token. Dans catalogue, commande et fidelity, la classe `AuthenticatedUser` récupère le rôle et les ids depuis le JWT, une fois la signature vérifiée avec la clé partagée (`APP_SECRET_KEY`). Par exemple, fidelity vérifie que le client du token est bien celui dont on débite les points.

users, lui, a les comptes dans sa base, donc son filtre relit le compte à chaque requête à partir de l'email du token.

### Justifications

Tout se joue sur la révocation d'un rôle. Avec le token, un rôle retiré n'est pris en compte qu'à l'expiration du token, qui dure 2 h 30 chez nous (`app.expiration-time` dans users). Avec un appel à users, il est pris en compte tout de suite, mais chaque requête dépend de users.

Dans le MVP, aucune route ne retire un rôle ou ne supprime un compte. La validation d'un commerce par l'admin, qui change bien pendant la vie d'un commerçant, est gardée dans la base de catalogue et pas dans le token. Le défaut du token ne nous gêne donc pas pour l'instant. À l'inverse, appeler users aurait rendu tous les services dépendants de lui, alors que le R2 (1.6.2) comptait déjà la panne de users parmi les risques. Avec le token, une panne de users bloque seulement ce qui passe par users (login, inscription, profil).

### Conséquences

Le problème de révocation touche aussi la déconnexion. Le front supprime seulement le cookie `token`, donc un token copié avant reste valable jusqu'à son expiration. Pour régler ça, il faudrait raccourcir la durée du token ou garder une liste des tokens révoqués, ce qui ramènerait une partie des appels à users.

## ADR-4 Resilience4j et les événements RabbitMQ sont reportés après le MVP

### Contexte

Le R2 prévoyait Resilience4j pour les appels entre services (2.4.6), pour arrêter d'appeler un service qui ne répond plus et renvoyer une réponse de secours. Il prévoyait aussi RabbitMQ pour ce qui n'attend pas de réponse, comme le crédit des points ou les notifications (1.4 et 2.4.5).

### Options envisagées

- Les mettre en place pour le rendu du MVP.
- Finir d'abord les fonctionnalités du MVP avec des appels REST simples, et ajouter Resilience4j et les événements ensuite.

### Décision

On a gardé la deuxième option. Aujourd'hui, aucun service n'a Resilience4j. RabbitMQ existe seulement dans catalogue, comme preuve de concept, avec deux files de test (`queueTest1` et `queueTest2`). Il n'y a pas encore d'événement métier.

### Justifications

Les fonctionnalités du MVP passaient avant, et le paiement marche déjà avec des appels REST. Ce qui est en place limite un peu les dégâts. Les erreurs des autres services sont transformées en exceptions métier, le crédit des points ne bloque pas le paiement, et l'appel à randomuser.me (images de profil) a un délai maximal de 2 secondes.

### Conséquences

Les appels entre services utilisent les délais par défaut de Spring, sans retry ni circuit breaker. Si catalogue ou fidelity répondent lentement, le paiement attend avec eux. Les notifications aux clients sont simulées par `MockNotificationAdapterOut`, qui écrit seulement un log. La suite prévue :

1. mettre un délai maximal sur tous les `RestClient` ;
2. ajouter Resilience4j, avec des retry sur les `GET` et un circuit breaker vers fidelity et catalogue ;
3. faire passer le crédit des points par RabbitMQ.

## ADR-5 Mise en place d'une EDA pour la création des utilisateurs

### Contexte

Notre application est décomposée en différents micro-services. Chaque micro-service a sa propre base de données.

Au démarrage du projet, nous avons commencé par la création d'un compte client. 

Puis le projet a évolué pour intégrer un compte fidélité lié au profil utilisateur sur un autre micro-service. 

Puis nous avons ajouté un portefeuille au client sur un autre micro-service. 

Puis nous nous sommes confrontés à la problématique suivante : comment garantir la cohérence des données entre les micro-services ?

### Problématique 

Comme vu dans la section précédente, la problématique abordée par ce document traite de la cohérence entre les données des micro-services et, dans notre cas, de comment la création d'un utilisateur peut enclencher la création de données dans d'autres micro-services (création du portefeuille, du compte fidélité…).

Des sous-problématiques liées sont : 
- Comment limiter le couplage entre les différents micro-services ?
- Comment les données déjà existantes doivent-elles évoluer ?

### Critères de sélection

- Couplage faible entre les micro-services
    - Le micro-service user ne doit pas dépendre ni faire d'appel direct à un autre
- Qualité de code
    - Le code doit rester lisible et simple à lire
- Ajout simple et rapide de micro-services
    - L'ajout d'un micro-service dépendant de la création d'un utilisateur doit être simple et rapide et ne pas impacter les micro-services existants.
- Prise en compte de l'existant
    - Les données existantes doivent être prises en compte.


### Solutions envisagées

Pour résoudre cette problématique, plusieurs solutions sont envisagées :

- Architecture EDA - Mise en place d'un topic rabbitMq, envoi d'un message pouvant être récupéré par les bons micro-services
- Création à la volée lors d'une requête au micro-service
- Couplage, appel aux différents micro-services nécessaires lors de la création.

#### EDA
```mermaid
flowchart LR
    E((Événement)) --> U[Microservice Users<br/>Producteur]
    U -- crée en base l'utilisateur --> DBU[[BDD <br> Users]]
    U -- publie --> T[[Topic<br/>client-created-event]]
    T -- s'abonne / informe --> B[Microservice Fidélité<br/>Consommateur] -- crée le compte de fidélité client --> DBF[Base de données fidélité]
    T -- s'abonne / informe --> C[Microservice Commande<br/>Consommateur] -- crée le portefeuille client --> DBC[Base de données commandes]
```


##### Description

Lors de la création d'un client, le micro-service envoie un message sur un topic rabbitMq avec un tag particulier permettant d'identifier qu'il s'agit de la création d'un client. Tous les micro-services ayant besoin d'effectuer des actions lors de la création d'un client écoutent le Topic et, lors de la réception d'un message, effectuent les actions nécessaires.

##### Avantages

- **Couplage faible** : Ils ont en commun le format pivot de la donnée, mais le micro-service client est complètement indépendant du reste du monde. <br> 
- **Pas de pertes de données** : Un autre avantage : découpler les applications permet de ne pas casser le processus principal si un autre micro-service est hors service. Si le micro-service fidelity est hors service, le micro-service users fonctionnera toujours et, lorsque fidelity sera en service, il récupérera les données qu'il a loupées pendant son sommeil. <br> 
- **Évolutif** : Si à l'avenir nous souhaitons intégrer un micro-service devant aussi exécuter des actions à la création d'un utilisateur, le micro-service user n'aura pas besoin d'être changé, il suffira de connecter le nouveau micro-service au topic.      
 
##### Inconvénients

- **Migration BDD** : Pour les comptes utilisateurs déjà créés en bdd côté user, il nous faut appliquer un script sql pour créer les données manquantes ; cela peut être complexe, car les données sont sur un autre micro-service. On pourrait aussi prendre en compte le temps de traitement, mais, pour notre cas, le projet est encore à son début et il a peu de données. <br> 
- **Configuration** : Nécessite plus de configuration via l'intégration de rabbitmq et l'ajout d'un format de données d'échange commun entre les micro-services. <br> 
- **Gestion d'erreurs** : Le plus gros point noir de cette méthode est la gestion d'erreur : en cas d'erreur d'un des micro-services, comment garantir que les données restent cohérentes ? Si le processus côté fidelity est en erreur, un utilisateur serait créé sans que son compte fidélité ne soit jamais créé. (Ce point trouve peut-être sa solution via la configuration de la gestion du rejeu côté rabbitmq.)


##### Validation des Critères 

- [x] Couplage faible entre les micro-services
    - [x] **Le micro-service users ne doit pas dépendre ni faire d'appel direct à un autre** :
        Avec cette solution, users est complètement indépendant du reste des micro-services, il publie simplement son message après avoir fait l'insertion en bdd. 
    
- [x] Qualité de code
    - [x] **Le code doit rester lisible et simple à lire** : 
       Le code de users reste lisible, seul un appel vers le topic est ajouté. Pour les autres micro-services, le code est lisible, il y a dans chaque micro-service un package d'entrée rabbitMq contenant un équivalent de contrôleur interceptant les messages du topic. **La partie migration de la donnée complexifie le code, mais n'impacte pas le code métier, elle est sur une partie à part côté configuration.**
    

- [x] Ajout simple et rapide de micro-services
    - [x] **L'ajout d'un micro-service dépendant de la création d'un utilisateur doit être simple et rapide et ne pas impacter les micro-services existants** : 
    Pour ajouter un micro-service, il suffit de le connecter au topic et d'ajouter une ligne à la table de migration de Users. La complexité sera à la connexion du premier micro-service, car il faudra développer le module de migration.


- [x] Prise en compte de l'existant
    - [x] **Les données existantes doivent être prises en compte** :
    Pour prendre en compte les données existantes, le micro-service users devra envoyer sur les nouveaux micro-services branchés les utilisateurs présents en bdd. Pour cela, l'ajout d'une table en bdd pourrait permettre d'indiquer au démarrage de l'application si un nouveau micro-service a été branché. Si c'est le cas, le micro-service users démarrera une méthode permettant d'envoyer par une queue renseignée en bdd l'ensemble des utilisateurs comme s'ils étaient créés individuellement. Les diagrammes ci-dessous détaillent ce processus.
    
###### Zoom sur la migration

Pour prendre en compte la migration des données existantes, un processus doit être mis en place. Lors de l'ajout d'un micro-service lié à un évènement du micro-service user, un script flyway devra être alimenté permettant de remplir une table de migration pouvant prendre le format illustré ci-dessous : 

```mermaid
erDiagram
    EVENT_MIGRATION {
        uuid      id                    PK
        varchar   event_type            "ex : client-created → choisit le handler"
        varchar   target_service        "ex : fidelity (informatif)"
        varchar   target_queue          "ex : fidelity.client-created"
        varchar   status                "NON_MIGREE (par défaut) | EN_COURS | MIGREE | ERREUR"
        timestamp migration_started_at  "borne haute : entités créées avant"
        timestamp last_cursor_date      "curseur : date de création de la dernière entité envoyée"
        varchar   last_cursor_id        "curseur : id de la dernière entité envoyée (uuid, int…)"
        int       sent_count
        int       attempt_count         "nombre de tentatives (relances après erreur)"
        text      error_message
        timestamp created_at
        timestamp finished_at
    }
```

Sur flyway, on renseigne pour cette table le champ event-type, le service cible pour faciliter la lecture d'un développeur et la queue visée. La procédure d'ajout est illustrée ci-dessous : 

```mermaid
flowchart TB
    subgraph AJOUT[Ajout d'un micro-service]
        A1(Ajout du micro-service) --> A2(Ajout dans la BDD Users<br/>du service et de l'événement) --> A3(Fin)
    end
```

Ensuite, côté User, toutes les 10 minutes, un scheduler analysera la base de données pour vérifier qu'aucune mise à jour n'est arrivée.
Si une mise à jour est arrivée, alors, en fonction de l'évènement renseigné, le micro-service va démarrer une méthode permettant de démarrer la migration d'une donnée (ici des utilisateurs). Cette méthode pourra se baser sur une méthode générique et devra tout d'abord indiquer qu'une migration est en cours, et ensuite prendre des paquets de données d'une table, les envoyer sur la queue renseignée et ensuite indiquer l'identifiant du dernier élément envoyé et sa date d'ajout en bdd. Cela permettra de boucler sur les paquets et de reprendre à la dernière erreur en cas de rejeu.
À la fin de la migration, la méthode indique que la migration est terminée.

Le processus du scheduler est expliqué par le schéma ci-dessous : 

```mermaid
flowchart TB
    subgraph SCHED[Scheduler]
        S1(Scheduler toutes les 10 minutes) --> S2{Une ligne de la table<br/>est-elle flaguée<br/>non migrée / en erreur ?}
        S2 -- Non --> S3(Fin)
        S2 -- Oui --> S4{Est-elle marquée<br/>en cours ?}
        S4 -- Oui --> S5(Fin)
        S4 -- Non --> S6(Démarrer la méthode<br/>en fonction de l'événement)
    end
    subgraph MIGR[Méthode de migration]
        M1(Méthode de migration) --> M0(Marquer la ligne en cours<br/>et enregistrer la date de début<br/>si première exécution)
        M0 --> M2{Reste-t-il des clients après<br/>le dernier couple date d'ajout, id<br/>et créés avant la date de début ?}
        M2 -- Oui --> M3(Récupérer un lot de clients<br/>triés par date d'ajout puis id)
        M3 --> M4(Envoi sur la queue renseignée)
        M4 --> M5(Enregistrer la date d'ajout et l'id<br/>du dernier client migré)
        M5 --> M2
        M2 -- Non --> M7(Marquer la ligne migrée) --> M8(Fin)
    end

    S6 -.-> M1
```

Au démarrage de l'application, une méthode vérifiera qu'aucune migration n'est marquée en cours. Si c'est le cas, cela signifie que la précédente n'a pas pu aboutir et qu'il faut la marquer en erreur pour qu'une autre puisse démarrer. 
Ce processus est illustré par le graphique ci-dessous.

```mermaid
flowchart TB
    subgraph START[Démarrage de l'application]
        D1(Au démarrage de l'appli) --> D2{Une ligne de la table<br/>est-elle flaguée<br/>en cours ?}
        D2 -- Non --> D3(Fin)
        D2 -- Oui --> D4(Mettre la migration en erreur) --> D5(Fin)
    end    
```

##### Conclusion

Cette solution est pleinement envisageable et même la plus adaptée à long terme, mais demande de prendre en compte la migration des données à l'ajout d'un micro-service.
Cependant, un gros point noir reste la prise en compte des données existantes : les données étant sur des bases séparées, cela complexifie la procédure.

#### Création à la volée 
```mermaid
flowchart LR
    E((Événement)) --> MU[Microservice Users<br/>Producteur] -- crée en base l'utilisateur --> DBU[[BDD <br> Users]]
    Utilisateur -- gagne des points --> F[Microservice Fidélité] -- crée le compte --> DBF[Base de données fidélité]
    Utilisateur -- recharge son portefeuille --> C[Microservice Commande] -- crée le portefeuille client --> DBC[Base de données commandes]
```

##### Description

Au lieu de créer les données lors de la création de l'utilisateur, on va les créer lorsque l'utilisateur en a besoin. Par exemple, à la création du client, rien n'est fait en dehors de users. Chez nous, le compte fidélité est créé au premier gain de points, avec la ville du token, et le porte-monnaie est créé à la première recharge.

##### Avantages

- **Couplage faible** : Les micro-services ne sont pas liés entre eux, la création d'un client n'interagit pas avec fidelity. <br>
- **Stockage** : Avec cette méthode, le stockage de données est plus léger : on n'a en base que les données qui ont au moins servi une fois ; si l'utilisateur n'a jamais consulté son compte fidélité, la base n'a jamais été encombrée (ceci est à relativiser avec le fait que très peu d'utilisateurs n'interagiront pas avec leurs données). <br> 
- **Pas de migration** : L'avantage de cette méthode est qu'il n'y a pas besoin de faire de migration à partir des données existantes (à condition que toutes les données nécessaires soient transmises au micro-service lors de la première interaction). <br> 
- **Erreurs à faible impact** : Contrairement à l'EDA, si le service provoque une erreur, dès lors qu'elle est corrigée et déployée par l'équipe de développement, n'importe quel utilisateur qui se reconnectera aura son compte créé.

##### Inconvénients

- **Compatibilité** : Un problème de cette solution est qu'elle suppose que, lorsque l'utilisateur se connectera, il enverra les infos nécessaires à la création de ressource sur le micro-service appelé. Dans la plupart des cas, cela sera vrai : le client, lors de sa connexion, envoie par son token son identifiant, sa ville associée, ce qui est nécessaire à la création du compte. Cependant, si une information était manquante, il devrait alors appeler le micro-service **users**, ajoutant alors du couplage.<br> 
- **Complexité du code** : Cette solution complexifie donc plus le code ; il faut penser à intégrer cette notion de création lors du premier appel sur les bons endpoints.
- **Incohérence** : Si certains appels ne sont pas encore pris en compte, cela risque d'entraîner des erreurs. Exemple : si la consultation d'un compte ne crée pas le compte, l'utilisateur aura une erreur.
- **Maintien dans le temps** : Plus le nombre d'endpoints va augmenter, plus la question de la maintenabilité se posera. Comment être sûr que tous les développeurs sont au courant de cette règle et l'appliquent bien ?

##### Validation des Critères 

- [x] Couplage faible entre les micro-services
    - [x] **Le micro-service users ne doit pas dépendre ni faire d'appel direct à un autre** :
        User n'est absolument pas impacté, tout est invisible pour lui, aucune opération n'est ajoutée.
    
- [ ] Qualité de code
    - [ ] **Le code doit rester lisible et simple à lire** : 
          Le code métier est plus complexe, il faut anticiper plus de cas. Si l'utilisateur veut recharger son compte ou le consulter, il faut prévoir qu'il n'existe peut-être pas encore.
    

- [x] Ajout simple et rapide de micro-services
    - [x] **L'ajout d'un micro-service dépendant de la création d'un utilisateur doit être simple et rapide et ne pas impacter les micro-services existants** : 
        L'ajout d'un micro-service est le plus simple possible côté infrastructure, mais légèrement plus complexe sur le développement, et demande de voir en amont quels endpoints sont susceptibles d'être appelés sans compte.


- [x] Prise en compte de l'existant
    - [x] **Les données existantes doivent être prises en compte** :
        Pas besoin de prendre l'existant, les données seront créées quand les clients s'en serviront pour la première fois.
    

##### Conclusion

Cette méthode est envisageable, mais semble moins réaliste, et surtout sur du long terme : si à l'avenir d'autres objets métier autres que le client devenaient dépendants d'autres micro-services (comme actuellement entre compte fidélité et client), il faudrait d'autant plus de vérifications sur l'existence ou non d'une donnée.

#### Appel http à la création

```mermaid
flowchart LR
    E((Événement)) --> U[Microservice Users]
    U -- 1 - crée en base l'utilisateur --> DBU[[BDD <br> Users]]
    U -- appel au microservice --> B[Microservice Fidélité] -- crée et renvoie le compte de fidélité client --> DBF[Base de données fidélité]
    U -- appel au microservice --> C[Microservice Commande] -- crée et renvoie le portefeuille client --> DBC[Base de données commandes]
```


##### Description

Cette méthode fonctionne de la façon suivante : lors de la création de l'utilisateur, le micro-service se charge d'appeler directement les autres micro-services liés.

##### Avantages

- **Infrastructure** : L'infrastructure reste simple, il n'y a pas à ajouter d'élément comme rabbitMq.

##### Inconvénients

- **Couplage fort** : 
    - Chaque modification d'un micro-service pourrait avoir des impacts sur le micro-service user.
    - Si un des micro-services tombe, la création d'un utilisateur est bloquée.

##### Validation des Critères 

- [ ] Couplage faible entre les micro-services
    - [ ] **Le micro-service users ne doit pas dépendre ni faire d'appel direct à un autre** :
        Le micro-service est ultra dépendant des autres, chaque modification du contrat d'un micro-service impactera users
    
- [x] Qualité de code
    - [x] **Le code doit rester lisible et simple à lire** : 
          Le code métier est lisible, on voit bien quelles sont les conséquences de la création d'un utilisateur. Cependant le code va s'alourdir avec l'ajout de micro-services liés, il faudra rajouter des adapters en plus...
    

- [ ] Ajout simple et rapide de micro-services
    - [ ] **L'ajout d'un micro-service dépendant de la création d'un utilisateur doit être simple et rapide et ne pas impacter les micro-services existants** : 
        Chaque ajout demande d'ajouter du code au micro-service users

- [ ] Prise en compte de l'existant
    - [ ] **Les données existantes doivent être prises en compte** :
        Chaque ajout demande d'appliquer une migration de données similaire à celle de la solution EDA.
    

##### Conclusion

Pour les clients, nous écartons cette solution. Plus le projet va évoluer, plus users devra grossir pour appeler tous les micro-services concernés. Nous l'utilisons quand même pour l'inscription d'un commerçant, où users appelle catalogue pour créer le commerce (ADR-1). Là, il n'y a qu'un service à appeler, et si catalogue ne répond pas, l'inscription échoue.


### Solution Retenue par le groupe pour le prochain MVP :

Aucune décision n'a encore été validée, cependant la création à la volée est ce qui est appliqué actuellement, malgré les problématiques qui y sont liées.
Le passage aux requêtes http directes est exclu, cependant l'EDA mérite qu'on se penche dessus.
