# DATA


----

[toc]

----

## Contexte

Notre projet ShoppingLocal est découpé en 5 microservices, et chaque microservices a sa propre base de données, afin d'avoir des microservices indépendants, mais également : 
- une meilleure performance : la charge n'est pas concentrée sur une seule base de données, mais sur plusieurs ;
- une meilleure sécurité : dans le cas où un attaquant accède à un microservice, on peut s'assurer qu'il n'a pas accès à l'entièreté des données du projet ;
- un déploiement et une migration différés : on peut mettre à jour une base de données sans casser les autres services. 

## Choix des bases de données

Nous avions eu le choix entre plusieurs _SGBD_ afin de gérer nos données (MySQL, PostGreSQL, Oracle, etc.). Nous avons choisi un outil open source et robuste : PostgreSQL.
Toutes nos bases de données sont donc en Postgre sur des ports différents : 

| Service      | Port postgreSQL |
| ------------ | --------------- |
| users        | 5441            |
| catalogue    | 5445            |
| commande     | 5444            |
| fidelity     | 5442            |
| statistiques | 5443            | 


## Persistance et migration

### Persistance

Pour lire et écrire en base, chaque microservice utilise **Spring Data JPA**. Cette brique s'appuie sur :
- **JPA** (Jakarta Persistence) : la norme Java qui décrit comment associer une classe Java à une table ;
- **Hibernate** : l'implémentation de JPA fournie par Spring Boot, qui génère les requêtes SQL ;
- le **driver JDBC PostgreSQL** et le pool de connexions **HikariCP**, qui gèrent la connexion à la base.

La persistance est isolée dans la couche <code>out/postgresdb/</code> des microservices : 
```
|-out/postgresdb/
|--entity/       
|--repository/   
|--mapper/     
|--adapter/ 
```



Hibernate ne crée pas les tables, ici c'est Flyway qui s'en charge.

### Migration

Afin de migrer les mêmes entités et données vers les bases de données en local de chacun et vers la base de données en production, nous utilisons *Flyway*, un outil de migration open source intégré à Springboot qui s'exécute au démarrage.

Il permet de lire la table `flyway_schema_history`, qui liste les scripts déjà appliqués à cette base puis de les exécuter dans l'ordre (il va exécuter que les scripts qui n'ont pas été appliqués).

Dans nos repositories, nous avons cette arborescence : 
```
|-main/
|--resources/
|---db/
|----migration/
|------V1.0.0__create_xxxx.sql
|------V1.0.1__create_xxxx.sql
|------V1.0.2__create_xxxx.sql
|----testdata/
|-----R__test_data.sql

```

Ces deux packages pemettent d'alimenter ou de modifier la base de données au fur et à mesure de nos développements. Le dossier <code>migration/</code> correspondent seulement les données qui vont être migrées une seule fois vers le serveur  distant. Quant aux données dans R__test_data, ce sont des données ajoutée sur la base local pour tester.

<code>application-local.properties</code> définit que Flyway doit lire à la fois les scripts dans migration/ et dans testdata : 
```
# application-local.properties
spring.flyway.locations=classpath:db/migration,classpath:db/testdata

```

## Schémas

Les schémas suivants montrent nos bases de données en format UML.

### Légende

**Cardinalités**

| Notation | Signification |
|---|---|
| `1` | Exactement un |
| `0..1` | Zéro ou un |
| `0..*` | Zéro ou plusieurs |
| `1..*` | Un ou plusieurs |

**Relations**

| Relation | Cardinalité | Description |
|---|---|---|
| `order_status` — `order` | 1 — 0..* | Un statut s'applique à plusieurs commandes ; une commande a un seul statut |
| `order` — `order_line` | 1 — 1..* | Une commande contient au moins une ligne |
| `order` — `transaction` | 1 — 0..* | Une commande peut générer plusieurs transactions |
| `wallet` — `transaction` | 0..1 — 0..* | Une transaction est liée à un portefeuille au plus |
| `transaction_type` — `transaction` | 1 — 0..* | Une transaction a exactement un type |

**Clés**

| Marqueur | Signification |
|---|---|
| <u>`xxx_id PK`</u> | Clé primaire (*Primary Key*), soulignée comme dans le schéma d'origine |

### Base de données Users
```mermaid
classDiagram
    direction TB

    class credentials {
        credential_id PK$
        password
    }

    class users {
        user_id PK$
        email
        first_name
        last_name
    }

    class admin {
        admin_id$
    }

    class client {
        client_id$
    }

    class employee {
        employee_id$
        role
        shop_id
    }

    class city {
        city_id PK$
        name
        zip_code
    }

    class country {
        country_id PK$
        name
    }

    credentials "1" -- "1" users
    users <|-- admin
    users <|-- client
    users <|-- employee
    note for users "Héritage {overlapping}"

    admin "0..*" -- "1" city
    client "0..*" -- "1" city
    city "0..*" -- "1" country
```

### Base de données Catalogue

```mermaid
classDiagram
    direction LR

    class product_type {
        name PK$
    }

    class product {
        product_id PK$
        name
        quantity
        price
        points_price
        earned_points
    }

    class product_bundle {
        quantity
    }

    class bundle {
        bundle_id PK$
        price
        name
    }

    class shop {
        shop_id PK$
        name
        siret_number
        status
    }

    class client_favorite_shop {
        client_favorite_shop_id PK$
        client_id
    }

    class opening_hours {
        opening_hours_id PK$
        day_of_week
        open_time
        close_time
    }

    class category {
        category_id PK$
        name
    }

    class address {
        address_id PK$
        road
        number
        complement
        city_id
    }

    product_type "1" -- "1..*" product
    product "0..*" -- "1" shop
    product "0..*" -- "0..*" bundle
    product_bundle .. product
    product_bundle .. bundle
    note for product_bundle "Classe d'association product ↔ bundle"

    client_favorite_shop "0..*" -- "1" shop
    shop "1" -- "0..*" opening_hours
    shop "0..*" -- "1" category
    shop "1" -- "1" address

    style product_bundle fill:#9b0020,stroke:#9b0020,color:#fff
```

### Base de données Commande

```mermaid
classDiagram
    direction LR

    class order_status {
        order_status_id PK$
        name
    }

    class order {
        order_id PK$
        client_id
        shop_id
        created_at
        ready_at
        pickup_deadline
        total_price
        qr_token
        pickup_code
        collected_at
    }

    class order_line {
        order_line_id PK$
        product_id
        product_name
        quantity
        payment_mode
        unit_price
        unit_points
    }

    class wallet {
        wallet_id PK$
        client_id
        balance
    }

    class transaction {
        transaction_id PK$
        date_transaction
        client_id
        shop_id
        amount
    }

    class transaction_type {
        transaction_type_id PK$
        name
    }

    order_status "1" -- "0..*" order
    order "1" -- "1..*" order_line
    order "1" -- "0..*" transaction
    wallet "0..1" -- "0..*" transaction
    transaction_type "1" -- "0..*" transaction
```

### Base de données Fidelity

```mermaid
classDiagram
    direction LR

    class loyalty_account {
        account_id PK$
        client_id
        city_id
        points_balance
        qr_code
        is_vfp
        lost_vfp_at
    }

    class points_transaction {
        points_transaction_id PK$
        points
        shop_id
        order_id
        reward_id
        date_transaction
    }

    class transaction_type {
        transaction_type_id PK$
        name
    }

    class reward_client {
        redemption_id PK$
        acquired_at
        expires_at
        used_at
    }

    class reward {
        reward_id PK$
        city_id
        shop_id
        name
        points_cost
        is_active
        vfp_only
    }

    loyalty_account "1" -- "0..*" points_transaction
    loyalty_account "1" -- "0..*" reward_client
    reward "1" -- "0..*" reward_client
    transaction_type "1" -- "0..*" points_transaction
```

### Base de données Statistiques
Ici, il s'agit d'un entrepôt de données : des données seront copiées des autres entités puis manipuler pour calculer, afficher etc.
Ce schéma est pour le moment hors scope car nous n'exploitons pas cette base lors du MVP.

