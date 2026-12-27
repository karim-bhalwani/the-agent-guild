# Example: E-commerce Product API Specification

## Feature Name & Overview

Build a REST API for managing products in an e-commerce platform. Core primitives: Product, Category, Inventory.

## File Structure

```text
src/
├── models/
│   ├── product.py
│   ├── category.py
│   └── inventory.py
├── routes/
│   ├── products.py
│   └── categories.py
└── services/
    └── product_service.py
```

## Caller Usage Sketch

Written before the internals, from the route handler's point of view:

```python
product = product_service.create(
    ProductCreate(name="Wireless Headphones", price=Decimal("99.99"), category_id="cat_456")
)
page = product_service.list(category_id="cat_456", page=1, limit=20)

try:
    product_service.create(ProductCreate(name="X", price=Decimal("1.00"), category_id="missing"))
except CategoryNotFoundError as err:
    raise HTTPException(status_code=404, detail=err.detail)
```

The handler needs no knowledge of inventory bookkeeping or call ordering, which confirms `product_service` is a deep module.

## Data Models

```python
# Product model with validation
class Product(BaseModel):
    id: str
    name: str
    description: Optional[str]
    price: Decimal
    category_id: str
    inventory_count: int
    created_at: datetime
    updated_at: datetime
```

## API Contracts

### GET /api/v1/products

- **Response**: `200 OK`

```json
{
  "products": [
    {
      "id": "prod_123",
      "name": "Wireless Headphones",
      "price": 99.99,
      "category": "Electronics"
    }
  ],
  "pagination": {
    "page": 1,
    "limit": 20,
    "total": 150
  }
}
```

### POST /api/v1/products

- **Request Body**:

```json
{
  "name": "Wireless Headphones",
  "description": "High-quality wireless headphones",
  "price": 99.99,
  "category_id": "cat_456"
}
```

- **Response**: `201 Created` with product data

## Architecture Diagrams

```mermaid
graph TD
    A[API Gateway] --> B[Product Service]
    B --> C[Product Repository]
    B --> D[Category Service]
    C --> E[(Database)]
    D --> E
```

## Dependency Map

| Module | Dependencies | Risk Level |
|--------|-------------|------------|
| Product Service | Category Service, Repository | Medium |
| Category Service | Repository | Low |
| Repository | Database | High |

## Replaceability Assessment

✅ All modules can be rewritten using only their interface contracts
✅ No circular dependencies
✅ Single responsibility principle maintained

## Error & Rescue Map

```text
CODEPATH / METHOD               | WHAT CAN GO WRONG          | EXCEPTION CLASS        | RESCUED? | RESCUE ACTION           | USER SEES             | TESTED?
--------------------------------|----------------------------|------------------------|----------|-------------------------|-----------------------|--------
ProductService.create           | Duplicate SKU              | IntegrityError         | Y        | Return 409              | "SKU already exists"  | Y
ProductService.create           | DB timeout                 | ConnectionTimeoutError | Y        | Retry 1x, then 503     | "Service unavailable" | Y
ProductService.create           | Invalid category_id        | ValidationError        | Y        | Return 422              | Field-level error     | Y
ProductService.get_by_id        | Product not found          | NotFoundError          | Y        | Return 404              | "Product not found"   | Y
CategoryService.list_categories | DB connection lost         | OperationalError       | Y        | Return cached + 200     | Stale but functional  | N <- FIX
```

**Critical Gaps:** None (all errors rescued). `CategoryService.list_categories` cache fallback needs test coverage.

## Acceptance Criteria

| ID     | Given                                   | When                                          | Then                                                   | Test Level  | Expected Value Source            |
| ------ | --------------------------------------- | --------------------------------------------- | ------------------------------------------------------ | ----------- | -------------------------------- |
| AC-001 | 150 products exist                      | `GET /api/v1/products?page=1&limit=20`        | `200 OK` with 20 products and `pagination.total = 150` | integration | Fixture `products_150.json`      |
| AC-002 | A product with SKU `WH-1` exists        | `POST /api/v1/products` with SKU `WH-1`       | `409` with "SKU already exists"                        | integration | Error & Rescue Map row 1         |
| AC-003 | `category_id` `cat_missing` is unknown  | `POST /api/v1/products` with `cat_missing`    | `422` with a field-level error on `category_id`        | unit        | Error & Rescue Map row 3         |
| AC-004 | The category database connection drops  | `CategoryService.list_categories()` is called | Cached categories are returned with `200 OK`           | unit        | Error & Rescue Map row 5         |
