# COMMUNICATION

[toc]

## Contexte


## Contrats d'API

Chaque microservice fournit son _Open API_ qui regroupe l'ensemble des paths et requêtes avec un exemple.

| Microservice | Lien Open API                                                      |
| ------------ | ------------------------------------------------------------------ |
| users        | <code>http://localhost:8081/api/users/swagger-ui/index.html</code> |
| catalogue    |   <code>http://localhost:8085/api/catalogue/swagger-ui/index.html</code>                                                                 |
| commande     | <code>http://localhost:8084/api/commande/swagger-ui/index.html</code>                                                                  |
| fidelity     |  <code>http://localhost:8082/api/fidelity/swagger-ui/index.html</code>                                                                  |
| statistiques             |    Pas encore développé                                                                |

## Evenements

La gestion des évènement n'a pas encore été développé sur nos micro-services, pour l'instant tous les échanges se font via des requêtes http synchrone. L'objectif est à termes de mettre en place la gestion d'évènement sur des actions pouvant dépendre de plusieurs micro-services.

En avançant dans nos développement nous avons identifié plusieurs évènement pouvant faire l'objet d'une mise en place d'une EDA : 

- La création d'un utilisateur
- Le paiement d'une commande

Ces deux évènementw semblent pouvoir déclencher des actions de façon asynchrone. 

### Création d'un utilisateur 

La création d'un client se déroule dans le micro-service `users`. Un client a différents objets qui peuvent être lié à lui comme un portefeuille ou un compte fidélité, mais ces éléments se trouvent sur différents micro-services. La création du compte cependant ne requiert pas la création immédiate de ces éléments il est donc parfaitement envisageable de simplement demander au autres micro-services de créer les ressources sans attendre de réponse. 
Le fait que le micro-service `users` n'ait pas attendre de retour permet de découpler la création des client du micro-service `users` des autres. Ainsi `users` ne pourrait qu'envoyer un message pouvant être reçu par n'importe quel micro-services (y compris lui même) via un Topic, cela permettant de ne pas bloquer le processus si un des différents micro-services n'est pas lancé ou encore de ne plus avoir a modifier `users` dès l'ajout d'un nouveau micro-service.  

#### Contrat possible

Pour l'instant les différents micro-services n'ont besoin que de l'identifiant du client et de son identifiant de ville une première version du contrat pourrait être : 

```json
{
 "clientId": "uuid",
 "userId": "uuid",
 "cityId": "uuid"
}
```

Nous avons rajouté un l'identifiant de l'utilisateur en anticipation. Modifier le contrat pourrait s'avérer fastidieux nous préférons donc mettre un champ en plus qui pourrait s'avérer utile à l'avenir.
Cela devrait permettre actuellement de créer un portefeuille au client à partir de l'id client et un compte fidélité à partir de l'identifiant client et de la ville. (Un compte fidélité pour un utilisateur pour une ville).

### Paiement 

Actuellement le paiement d'une commande est en synchrone, hors il semble tout a fait envisageable de le passer en asynchrone. Lors du paiement un message s'envoi indiquant le paiement d'une commande avec l'identifiant de la commande, son montant et le moyen de paiement. Le micro service gérant le paiement se charge ensuite de vérifier que le solde est suffisant pour payer et renvoi un message en asynchrone pour valider ou refuser le paiement. 
Cela permettrait nottament d'envoyer des notifications indiquant l'évolution du statut de la commande. En plus de cela, cette évolution simplifierai le code du micro-service de `commande` qui appelle actuellement le micro-service `fidelity` en cas de paiement par compte de fidélité ou lui même en cas de paiement par carte. Avec cette modification, il enverrai un appel pour demander le paiement sans distinction de type. 

**Cependant**, cela pourrait entrainer de nouvelles problématiques métier très impactantes. Les communications etant en asynchrone que ce passerait-il si la micro-services de fidélité n'est pas disponible lors du paiement, la commande reste en attente jusqu'au rédémarrage du micro-service `fidélity` pouvant entrainer un paiement de commande plusieurs heures après la commande. Ou dans le pire des cas si le micro-services de commande tombe entre la demande paiement et la validation. Le compte est débité mais la commande pas validé. 

**Pour cette décision, un ADR sera réalisé pour la préparation du MVP2 afin de déterminer si l'application de l'architecture EDA est réelement bénéfique au projet**

#### Contrat 

Si la décision est validée, le contrat pourrait prendre la forme suivante : 

```json
{
 "clientId": "uuid",
 "userId": "uuid",
 "cityId": "uuid",
 "orderId": "uuid",
 "amount": "number",
 "paymentMode": "FIDELITY|MONEY"
}
```

Les identifiants `client`, `utilisateur` et de la `ville` pourrait être essentiel pour identifier le compte a débiter. 
L'identifiant de la commande servira à mettre à jour le statut de la commande en renvoyant un message asynchrone après le controle.
Le montant servira à debiter la bonne somme du compte.
Le moyen de paiement servira a determiner si le micro-services recevant le message doit le traiter (Exemple : `commande` ne traitera pas un message avec un moyen de paiement marqué `FIDELITY`).


## Gestion des erreurs

Nous avons un ensemble d'erreurs métiers : 

### Users

Ce micro-service gère l’authentification, les comptes, les JWT et les rôles

| users                       | Description                                                                                | Statut          |
| --------------------------- | ------------------------------------------------------------------------------------------ |:--------------- |
| AlreadyRegisterException    | lorsqu'un client est déjà inscrit avec l'adresse e-mail                                    | 409 Conflict    |
| ShopAlreadyExistsException  | lorsqu'un commerçant est déjà inscrit avec le n° siret / email fournis                     | 409 Conflict    |
| UnknownReferenceException   | affiche lorsqu'un client saisit une ville qui n'existe pas en base                         | 400 Bad Request |
| CatalogueException          | lorsque le service Catalogue est injoignable                                              | 502 Gateway     |
| CatalogueNotFoundException  | lorsqu'on ne trouve pas le commerçant en base                                                                                           | 404 Not Found   |
| UserNotFoundException       | lorsque l'utilisateur est introuvable (pas de compte existant)                             | 404 Not Found   |
| InvalidCredentialsException | lorsque l'utilisateur a fait une erreur de saisie sur ses identifiants e-mail/mot de passe | 401 Unauthorize |


### Catalogue

Ce micro-service gère les produits, les commerçants, leurs horaires, lots, stocks et offres.

| catalogue                       | Description                                                                                                         | Statut          |
| ------------------------------- | ------------------------------------------------------------------------------------------------------------------- | --------------- |
| ShopAlreadyExistsException      | lorsqu'un commerçant existe déjà en base (en lien avec l'inscription au niveau du microservice user)                | 409 Conflict    |
| ShopNotFoundException           | lorsqu'un commerçant renseigné n'existe pas                                                                         | 404 Not Found   |
| DataIntegrityViolationException | lorsqu'une donnée entre en conflit avec une donnée existante en base (exemple, le n° siret)                         | 409 Conflict    |
| OpeningHoursNotValidException   | lorsque la saisie des horaires d'ouverture n'est pas correcte (heure de fin avant début, heure non renseignée etc.) | 400 Bad Request |


### Commande
Ce micro-service gère le panier, la réservation et le click & collect, le paiement et les QR-codes.

| commande                                | Description                                                                                       | Statut                  | 
| --------------------------------------- | ------------------------------------------------------------------------------------------------- | ----------------------- | --- | --- |
| PRODUCT_NOT_FOUND                       | Ce commerçant ne vend pas ce produit.                                                             | 404 Not Found           |     |     |
| CART_ITEM_NOT_FOUND                     | Cet article n'est pas dans le panier.                                                             | 404 Not Found           |     |     |
| PRODUCT_UNAVAILABLE                     | Le produit est en rupture de stock, ou le stock est insuffisant (« Il ne reste que N … »).        | 409 Conflict            |     |     |
| CART_OTHER_SHOP                         | Le panier contient déjà des articles d'un autre commerçant.                                       | 409 Conflict            |     |     |
| NOT_ENOUGH_WALLET                       | Le solde du portefeuille ne suffit pas pour payer le total.                                       | 409 Conflict            |     |     |
| NOT_ENOUGH_POINTS                       | Le solde de points ne suffit pas pour payer en points.                                            | 409 Conflict            |     |     |
| NOT_ENOUGH_POINTS                       | Fidelity a refusé le débit, parce que le solde a changé entre la vérification et le paiement.     | 409 Conflict            |     |     |
| INVALID_REQUEST                         | La requête est invalide (le message dépend du cas).                                               | 400 Bad Request         |     |     |
| INVALID_REQUEST                         | Le panier est vide.                                                                               | 400 Bad Request         |     |     |
| INVALID_REQUEST                         | Un article du panier ne peut pas être payé en points.                                             | 400 Bad Request         |     |     |
| CATALOGUE_UNAVAILABLE                   | Le service catalogue ne répond pas, donc la disponibilité des articles ne peut pas être vérifiée. | 503 Service Unavailable |     |     |
| FIDELITY_UNAVAILABLE                    | Le service fidélité ne répond pas.                                                                | 503 Service Unavailable |     |     |
| INVALID_REQUEST                         | Le corps JSON est illisible : « Requête invalide. »                                               | 400 Bad Request         |     |     |
| DataIntegrityViolationException         | Le panier a été modifié en même temps : « réessayez ».                                            | 409 Conflict           |     |     |
| ResponseStatusException (OrderService)  | La commande est introuvable.                                                                      | 404 Not Found         |     |     |
| ResponseStatusException (WalletService) | Le montant rechargé est ≤ 0.                                                                      | 400 Bad Request       |     |     |
| ResponseStatusException (WalletService) | La recharge ferait dépasser 200 € au portefeuille.                                                | 400 Bad Request       |     |     |
| Non authentifié (SecurityConfig)        | Le JWT est absent ou invalide.                                                                    | 401 Unauthorized      |     |     |

### Fidelity

Ce micro-service gère le programme de fidélité client avec son portefeuille, les points de fidélité et celui des commerçants, ainsi que le statut VFP et les avantages.

| fidelity                        | Description                                                                          | Statut          |
| ------------------------------- | ------------------------------------------------------------------------------------ | --------------- |
| NoFidelityAccountException      | lorsque le compte de fidélité n'existe pas                                           | 404 Not Found   |
| NotEnoughPointsException        | lors d'un paiement avec les points de fidélité mais que le solde n'est pas suffisant | 409 Conflict    |
| InvalidPointsOperationException | lorsqu'il y a une erreur lors de la transaction des points de fidélité               | 400 Bad Request |

## Résilience

Pour l'instant, la résilience entre nos micro-services se fait principalement via la gestion des erreurs présentée au-dessus. Lorsqu'un appel vers un autre micro-service échoue, l'adapter récupère l'erreur et la transforme en erreur métier (Exemple : `FIDELITY_UNAVAILABLE` ou `CATALOGUE_UNAVAILABLE` dans `commande`, renvoyées en 503). Aucun timeout n'a encore été configuré sur les appels entre micro-services, ils utilisent donc les délais par défaut. Le seul timeout présent est sur l'appel à l'API externe randomuser dans `users`.

Il n'y a pas non plus de saga. Dans le cas du paiement en points, `commande` appelle `fidelity` en dernier, à l'intérieur de la transaction, donc si le débit des points échoue tout est annulé et la commande n'est pas payée. Pour le paiement par portefeuille, nous avons fait le choix de ne pas bloquer la commande si le crédit des points échoue, elle est payée quand même et le client ne reçoit simplement pas ses points.

Concernant le retry et le circuit breaker, Resilience4j a été choisi lors du R2 et un POC a été réalisé sur la branche `poc/res4j` du micro-service `commande` (pas encore mergée). Celui-ci ajoute un `@CircuitBreaker` et un `@Retry` sur l'appel de test de `commande` vers `catalogue`. Le circuit s'ouvre pendant 10 secondes dès que la moitié des 4 derniers appels sont en échec, et le retry relance l'appel une fois au bout de 500 ms. En cas d'échec, ou si le circuit est ouvert, une méthode de secours renvoie "Catalogue indisponible" à la place de l'erreur. Un test unitaire vérifie que le circuit s'ouvre bien au 4ème échec, le POC n'est pas encore branché sur les vrais appels entre micro-services.
